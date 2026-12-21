import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';
import '../config/app_config.dart';
import '../services/connectivity_service.dart';
import '../services/cache_service.dart';
import '../services/url_interceptor_service.dart';

class WebViewScreen extends StatefulWidget {
  final AppConfig config;
  const WebViewScreen({super.key, required this.config});
  @override
  State<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewScreen> {
  late final WebViewController _controller;
  late final ConnectivityService _connectivity;
  late final CacheService _cache;
  late final URLInterceptorService _interceptor;
  final FocusNode _focusNode = FocusNode();

  // UA Cobalt 25 Android TV (TVHTML5 / Amlogic) agar YouTube memuat Leanback TV
  static const String _tvUA =
      'Mozilla/5.0 (Linux; Android 12; Amlogic S905X) AppleWebKit/537.36 (KHTML, like Gecko) Cobalt/25.0.0-gold (Generic/Android) Safari/537.36';

  bool? _prevConn;
  bool _canGoBack = false;
  String? _userScriptCache;
  String _currentUrl = '';

  bool _isYouTubeUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.endsWith('youtube.com') || host == 'youtu.be';
  }

  @override
  void initState() {
    super.initState();
    _applyTvDisplay();
    _initServices();
    _initWebView();
  }

  Future<void> _applyTvDisplay() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _initServices() {
    _connectivity = ConnectivityService();
    _cache = CacheService();
    _interceptor = URLInterceptorService(
      nativeUrlPrefixes: widget.config.nativeUrlHandlers,
    );
    _connectivity.initialize();
    _connectivity.connectionStatus.listen((connected) {
      if (!mounted) return;
      if (_prevConn == null) {
        _prevConn = connected;
        return;
      }
      if (_prevConn != connected) {
        if (!connected) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Sei offline'),
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ));
        } else {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Connessione ripristinata'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ));
          _controller.reload();
        }
        _prevConn = connected;
      }
    });
  }

  Future<void> _injectEarlyPatch() async {
    final uaJson = jsonEncode(_tvUA);
    final js = '''
(function(){
  if (!window.__earlyPatch) {
    window.__earlyPatch = true;
    var orig = JSON.parse;
    JSON.parse = function() {
      var r = orig.apply(this, arguments);
      try {
        if (r) {
          if (r.adPlacements) r.adPlacements = [];
          if (r.playerAds) r.playerAds = false;
          if (r.adSlots) r.adSlots = [];
        }
      } catch(e){}
      return r;
    };
    try {
      Object.defineProperty(navigator, 'userAgent', { get: function(){ return $uaJson; } });
      Object.defineProperty(navigator, 'platform', { get: function(){ return 'Linux armv8l'; } });
      Object.defineProperty(navigator, 'webdriver', { get: function(){ return false; } });
    } catch(e){}
  }
})();
''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<void> _injectPolyfillsAndUserScript() async {
    const polyfills = r'''
(function(){
  if (!window.NetworkBridge) {
    window.NetworkBridge = {
      fetch: function(url, videoID) {
        if (window.NetworkBridgeChannel) {
          window.NetworkBridgeChannel.postMessage(JSON.stringify({url: url, videoID: videoID}));
        }
      }
    };
  }
  if (!window.ExitBridge) {
    window.ExitBridge = {
      onExitCalled: function() {
        if (window.ExitBridgeChannel) window.ExitBridgeChannel.postMessage('exit');
      }
    };
  }
})();
''';
    try {
      await _controller.runJavaScript(polyfills);
    } catch (_) {}

    if (_userScriptCache == null) {
      try {
        _userScriptCache = await rootBundle.loadString('assets/userscripts.js');
      } catch (e) {
        debugPrint('Gagal membaca assets/userscripts.js: $e');
        return;
      }
    }

    final wrapped = '''
(function(){
  if (window.__notubetvInjected) return;
  window.__notubetvInjected = true;
  try {
    ${_userScriptCache!}
  } catch (e) {
    console.error('UserScript error', e);
  }
})();
''';
    try {
      await _controller.runJavaScript(wrapped);
    } catch (e) {
      debugPrint('Gagal menyuntikkan userscript: $e');
    }
  }

  Future<void> _injectAll(String url) async {
    if (_isYouTubeUrl(url)) {
      await _injectPolyfillsAndUserScript();
    }
  }

  Future<void> _sendNativeKey(int keyCode) async {
    try {
      final ok = await const MethodChannel('com.example.webwrap/native_click')
          .invokeMethod('sendKey', {'keyCode': keyCode});
      if (ok == true) return;
    } catch (e) {
      debugPrint('Native key gagal: $e');
    }
  }

  Future<bool> _showExitDialog(BuildContext ctx) async {
    final res = await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Keluar Aplikasi?', style: TextStyle(color: Colors.white)),
        content: const Text('Apakah Anda yakin ingin keluar dari aplikasi?',
            style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(c).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(c).pop(true),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  Future<void> _handleExitRequest() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      _updateCanGoBack();
      return;
    }
    if (!mounted) return;
    final ok = await _showExitDialog(context);
    if (ok) SystemNavigator.pop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;

    // Tombol Back remote
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.goBack) {
      _handleExitRequest();
      return KeyEventResult.handled;
    }

    // DPAD & OK -> KeyEvent Android asli
    if (k == LogicalKeyboardKey.arrowUp) {
      _sendNativeKey(19); // KEYCODE_DPAD_UP
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _sendNativeKey(20); // KEYCODE_DPAD_DOWN
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft) {
      _sendNativeKey(21); // KEYCODE_DPAD_LEFT
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight) {
      _sendNativeKey(22); // KEYCODE_DPAD_RIGHT
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA) {
      _sendNativeKey(23); // KEYCODE_DPAD_CENTER
      return KeyEventResult.handled;
    }

    // Tombol media remote
    if (k == LogicalKeyboardKey.mediaPlayPause) {
      _sendNativeKey(85); // KEYCODE_MEDIA_PLAY_PAUSE
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      _sendNativeKey(126); // KEYCODE_MEDIA_PLAY
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      _sendNativeKey(127); // KEYCODE_MEDIA_PAUSE
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaFastForward) {
      _sendNativeKey(90); // KEYCODE_MEDIA_FAST_FORWARD
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaRewind) {
      _sendNativeKey(89); // KEYCODE_MEDIA_REWIND
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  bool _isAllowedHost(String target, String? baseHost) {
    const allowed = [
      'youtube.com',
      'youtu.be',
      'googlevideo.com',
      'ggpht.com',
      'gstatic.com',
      'google.com',
      'googleusercontent.com',
      'accounts.google.com',
      'consent.youtube.com',
      'ytimg.com',
    ];
    if (baseHost != null && (target == baseHost || target.endsWith('.$baseHost'))) {
      return true;
    }
    for (final d in allowed) {
      if (target == d || target.endsWith('.$d')) return true;
    }
    return false;
  }

  Future<void> _onNetworkBridgeMessage(String message) async {
    try {
      final map = jsonDecode(message) as Map<String, dynamic>;
      final url = map['url'] as String;
      final videoID = map['videoID'] as String?;
      final client = HttpClient();
      Map<String, dynamic> payload = {'segments': <dynamic>[]};
      try {
        final req = await client.getUrl(Uri.parse(url));
        final resp = await req.close();
        if (resp.statusCode == 200) {
          final body = await resp.transform(utf8.decoder).join();
          final data = jsonDecode(body);
          if (data is List) {
            for (final item in data) {
              if (item is Map && item['videoID'] == videoID) {
                payload = Map<String, dynamic>.from(item);
                break;
              }
            }
          } else if (data is Map && data['segments'] != null) {
            payload = Map<String, dynamic>.from(data);
          }
        }
      } catch (_) {
      } finally {
        client.close();
      }
      final payloadStr = jsonEncode(payload);
      final jsArg = jsonEncode(payloadStr);
      await _controller.runJavaScript(
          'window.onNetworkBridgeResponse && window.onNetworkBridgeResponse($jsArg);');
    } catch (_) {
      await _controller.runJavaScript(
          'window.onNetworkBridgeResponse && window.onNetworkBridgeResponse("{\\"segments\\":[]}");');
    }
  }

  Future<void> _initWebView() async {
    late final PlatformWebViewControllerCreationParams params;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback:
            widget.config.webview.allowInlineMediaPlayback,
        mediaTypesRequiringUserAction: widget.config.webview.allowMediaPlayback
            ? const <PlaybackMediaTypes>{}
            : {PlaybackMediaTypes.audio, PlaybackMediaTypes.video},
      );
    } else {
      params = const PlatformWebViewControllerCreationParams();
    }
    final WebViewController controller =
        WebViewController.fromPlatformCreationParams(params);

    if (controller.platform is AndroidWebViewController) {
      AndroidWebViewController.enableDebugging(false);
      (controller.platform as AndroidWebViewController)
          .setMediaPlaybackRequiresUserGesture(
        !widget.config.webview.allowMediaPlayback,
      );
    }

    if (widget.config.webview.clearCookiesOnStart) {
      await WebViewCookieManager().clearCookies();
    }

    final baseUri = Uri.tryParse(widget.config.app.websiteUrl);

    controller
      ..setJavaScriptMode(widget.config.webview.enableJavascript
          ? JavaScriptMode.unrestricted
          : JavaScriptMode.disabled)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel(
        'NetworkBridgeChannel',
        onMessageReceived: (JavaScriptMessage msg) {
          _onNetworkBridgeMessage(msg.message);
        },
      )
      ..addJavaScriptChannel(
        'ExitBridgeChannel',
        onMessageReceived: (JavaScriptMessage msg) {
          if (msg.message == 'exit') _handleExitRequest();
        },
      )
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (int progress) {},
        onPageStarted: (String url) {
          _currentUrl = url;
          _cache.saveLastUrl(url);
          _injectEarlyPatch();
        },
        onUrlChange: (UrlChange change) {
          final url = change.url;
          if (url != null) {
            _currentUrl = url;
            if (_isYouTubeUrl(url)) {
              _controller.runJavaScript(
                  "window.dispatchEvent(new HashChangeEvent('hashchange'));");
            }
          }
        },
        onPageFinished: (String url) async {
          _currentUrl = url;
          _updateCanGoBack();
          await _injectAll(url);
          try {
            _cache.cachePage(url, await _controller.getTitle() ?? 'TV');
          } catch (_) {}
        },
        onWebResourceError: (WebResourceError error) {
          if ((error.isForMainFrame ?? false) && error.errorCode != -999) {
            debugPrint('WV: ${error.description}');
          }
        },
        onHttpError: (HttpResponseError error) =>
            debugPrint('HTTP: ${error.response?.statusCode}'),
        onNavigationRequest: (NavigationRequest request) {
          final native = _interceptor.handleNavigationRequest(request.url);
          if (native == NavigationDecision.prevent) {
            return NavigationDecision.prevent;
          }
          if (request.isMainFrame) {
            final uri = Uri.tryParse(request.url);
            if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
              final target =
                  uri.host.replaceFirst(RegExp(r'^www\.'), '').toLowerCase();
              final base = baseUri?.host
                  .replaceFirst(RegExp(r'^www\.'), '')
                  .toLowerCase();
              if (!_isAllowedHost(target, base)) {
                return NavigationDecision.prevent;
              }
            }
          }
          return native;
        },
      ));

    await controller.setUserAgent(_tvUA);
    await controller.loadRequest(Uri.parse('https://www.youtube.com/tv'));

    if (widget.config.webview.clearCacheOnStart) {
      _cache.clearCache(controller);
    } else {
      _cache.enableWebViewCache(controller);
    }

    _controller = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _updateCanGoBack() async {
    final can = await _controller.canGoBack();
    if (mounted && can != _canGoBack) setState(() => _canGoBack = can);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _connectivity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleExitRequest();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox.expand(
          child: Focus(
            focusNode: _focusNode,
            autofocus: true,
            onKeyEvent: _onKey,
            child: ExcludeFocus(
              child: WebViewWidget(controller: _controller),
            ),
          ),
        ),
      ),
    );
  }
}
