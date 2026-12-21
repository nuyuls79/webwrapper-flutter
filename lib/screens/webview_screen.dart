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

  // UA Cobalt 25 Android TV (seperti TVHTML5 / Amlogic S905X)
  static const String _tvUA =
      'Mozilla/5.0 (Linux; Android 12; Amlogic S905X) AppleWebKit/537.36 (KHTML, like Gecko) Cobalt/25.0.0-gold (Generic/Android) Safari/537.36';
  static const String _desktopUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  static const String _mobileUA =
      'Mozilla/5.0 (Linux; Android 13; itel P55) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  int _uaMode = 0; // 0 = TV (Cobalt), 1 = Desktop, 2 = HP
  bool? _prevConn;
  bool _canGoBack = false;
  Offset? _startPos;
  double _dragDist = 0;
  bool _dragging = false;
  static const double _edge = 20;

  int _fitMode = 0;
  static const List<String> _fitLabels = ['Fit', 'Penuh', 'Stretch'];
  static const List<IconData> _fitIcons = [
    Icons.fit_screen,
    Icons.fullscreen,
    Icons.aspect_ratio,
  ];

  String? _userScriptCache;
  String _currentUrl = '';

  String get _currentUA =>
      _uaMode == 0 ? _tvUA : (_uaMode == 1 ? _desktopUA : _mobileUA);
  String get _uaLabel =>
      _uaMode == 0 ? 'TV' : (_uaMode == 1 ? 'Desktop' : 'HP');
  IconData get _uaIcon => _uaMode == 0
      ? Icons.tv
      : (_uaMode == 1 ? Icons.desktop_windows : Icons.phone_android);

  bool get _isTvMode => _uaMode == 0;

  bool _isYouTubeUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.endsWith('youtube.com') || host == 'youtu.be';
  }

  bool _isYouTubeTvUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    return uri.host.toLowerCase().contains('youtube.com') &&
        uri.path.startsWith('/tv');
  }

  @override
  void initState() {
    super.initState();
    _initServices();
    _initWebView();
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

  Future<void> _cycleFit() async {
    setState(() => _fitMode = (_fitMode + 1) % 3);
    await _applyFit();
  }

  Future<void> _cycleUA() async {
    setState(() => _uaMode = (_uaMode + 1) % 3);
    await _controller.setUserAgent(_currentUA);
    if (_isYouTubeUrl(_currentUrl)) {
      if (_uaMode == 0) {
        await _controller.loadRequest(Uri.parse('https://www.youtube.com/tv'));
      } else if (_uaMode == 1) {
        await _controller.loadRequest(Uri.parse('https://www.youtube.com/'));
      } else {
        await _controller.loadRequest(Uri.parse('https://m.youtube.com/'));
      }
    } else {
      await _controller.reload();
    }
  }

  Future<void> _openSettings() async {
    try {
      await _controller.runJavaScript(
          'if (window.modernUI) { window.modernUI(); }');
    } catch (_) {}
  }

  Future<void> _applyFit() async {
    final css = _fitMode == 0
        ? 'video{object-fit:contain!important;max-width:100vw!important;max-height:100vh!important;}iframe{object-fit:contain!important;}'
        : _fitMode == 1
            ? 'video{object-fit:cover!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;}iframe{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;object-fit:cover!important;}'
            : 'video{object-fit:fill!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;}iframe{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;object-fit:fill!important;}';
    final js =
        '(function(){var id="webwrap-fit-style";var old=document.getElementById(id);if(old)old.remove();var s=document.createElement("style");s.id=id;s.innerHTML=${jsonEncode(css)};document.head.appendChild(s);})();';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  // Patch awal: adblock JSON + spoof UA TV agar YouTube tidak redirect ke m.youtube
  Future<void> _injectEarlyPatch(String url) async {
    final uaJson = jsonEncode(_currentUA);
    final platform = _uaMode == 0 ? 'Linux armv8l' : 'Linux armv8l';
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
      Object.defineProperty(navigator, 'platform', { get: function(){ return '$platform'; } });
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
  if (!window.__tubeSendKey) {
    window.__tubeSendKey = function(key, code, keyCode) {
      function fire(type) {
        var ev = new KeyboardEvent(type, { key: key, code: code, bubbles: true, cancelable: true });
        try {
          Object.defineProperty(ev, 'keyCode', { get: function(){ return keyCode; } });
          Object.defineProperty(ev, 'which', { get: function(){ return keyCode; } });
        } catch(e) {}
        var active = document.activeElement;
        var target = (active && active !== document.body) ? active : document;
        target.dispatchEvent(ev);
      }
      fire('keydown');
      setTimeout(function(){ fire('keyup'); }, 40);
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

  Future<void> _injectGeneralAdBlock() async {
    const js = r'''
(function() {
  if (window.__adBlockActive) return;
  window.__adBlockActive = true;
  window.open = function() {
    return {
      closed: false, focus: function(){}, blur: function(){},
      close: function(){ this.closed = true; },
      location: { href: '', replace: function(){}, assign: function(){} },
      document: { open: function(){}, write: function(){}, close: function(){} }
    };
  };
  window.alert = function(){};
  window.confirm = function(){ return false; };
  setInterval(function() {
    var sels = ['iframe[src*="doubleclick"]','iframe[src*="exoclick"]','iframe[src*="popunder"]','ins.adsbygoogle','div[id*="google_ads"]'];
    sels.forEach(function(s){ try{ document.querySelectorAll(s).forEach(function(el){ el.remove(); }); }catch(e){} });
    try {
      document.querySelectorAll('iframe').forEach(function(f){
        var allow = f.getAttribute('allow') || '';
        if (allow.indexOf('autoplay') === -1) {
          f.setAttribute('allow', (allow + '; autoplay; encrypted-media; fullscreen; picture-in-picture').trim());
        }
      });
    } catch(e){}
  }, 1000);

  function getFocusable() {
    var sel = 'a[href],button,video,[tabindex],[role="button"],[onclick],.btn';
    return Array.prototype.slice.call(document.querySelectorAll(sel)).filter(function(el){
      if (el.tagName === 'INPUT') return false;
      var r = el.getBoundingClientRect();
      var s = window.getComputedStyle(el);
      return r.width > 10 && r.height > 10 && s.display != 'none' && s.visibility != 'hidden' && s.opacity != '0';
    });
  }
  window.__tvNav = {
    move: function(dir) {
      var list = getFocusable();
      if (!list.length) return;
      var cur = document.activeElement;
      if (!cur || list.indexOf(cur) == -1) { list[0].focus(); return; }
      var cr = cur.getBoundingClientRect();
      var cx = cr.left + cr.width / 2, cy = cr.top + cr.height / 2;
      var best = null, bestScore = 1e9;
      list.forEach(function(el){
        if (el == cur) return;
        var r = el.getBoundingClientRect();
        var x = r.left + r.width / 2, y = r.top + r.height / 2;
        var dx = x - cx, dy = y - cy, ok = false;
        if (dir == 'down' && dy > 10 && Math.abs(dx) < Math.abs(dy) * 2.5) ok = true;
        if (dir == 'up' && dy < -10 && Math.abs(dx) < Math.abs(dy) * 2.5) ok = true;
        if (dir == 'right' && dx > 10 && Math.abs(dy) < Math.abs(dx) * 2.5) ok = true;
        if (dir == 'left' && dx < -10 && Math.abs(dy) < Math.abs(dx) * 2.5) ok = true;
        if (ok) { var d = Math.sqrt(dx*dx + dy*dy); if (d < bestScore) { bestScore = d; best = el; } }
      });
      if (best) best.focus();
    },
    select: function() {
      var el = document.activeElement;
      if (el && el !== document.body) { try { el.click(); } catch(e){} }
    },
    forcePlay: function() {
      var v = document.querySelector('video');
      if (!v) return false;
      var p = v.play();
      if (p && p.catch) p.catch(function(){ v.muted = true; v.play().catch(function(){}); });
      return true;
    },
    getActiveCenter: function() {
      var el = document.activeElement;
      if (!el || el === document.body || el.tagName === 'INPUT') return null;
      var r = el.getBoundingClientRect();
      if (r.width <= 0 || r.height <= 0) return null;
      return {x: r.left + r.width / 2, y: r.top + r.height / 2};
    }
  };
})();
''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<void> _injectAll(String url) async {
    if (_isYouTubeTvUrl(url)) {
      await _injectPolyfillsAndUserScript();
    } else if (_isYouTubeUrl(url)) {
      await _injectGeneralAdBlock();
      await _injectPolyfillsAndUserScript();
    } else {
      await _injectGeneralAdBlock();
    }
    await _applyFit();
  }

  Future<void> _sendTvKey(String key, String code, int keyCode) async {
    try {
      await _controller.runJavaScript(
          'window.__tubeSendKey && window.__tubeSendKey("$key","$code",$keyCode);');
    } catch (_) {}
  }

  Future<void> _trustedTap() async {
    try {
      await _controller.runJavaScript(
          '(function(){if(window.__tvNav&&window.__tvNav.forcePlay){window.__tvNav.forcePlay();return true;}return false;})();');
    } catch (_) {}
    try {
      final raw = await _controller.runJavaScriptReturningResult(
          'JSON.stringify(window.__tvNav&&window.__tvNav.getActiveCenter?window.__tvNav.getActiveCenter():null)');
      var str = raw.toString().trim();
      if (str.startsWith('"') && str.endsWith('"')) {
        try { str = jsonDecode(str) as String; } catch (_) {}
      }
      if (str.isNotEmpty && str != 'null' && str != '""') {
        final map = jsonDecode(str) as Map<String, dynamic>;
        final dpr = MediaQuery.of(context).devicePixelRatio;
        final size = MediaQuery.of(context).size;
        final x = ((map['x'] as num).toDouble() * dpr).clamp(0.0, size.width * dpr);
        final y = ((map['y'] as num).toDouble() * dpr).clamp(0.0, size.height * dpr);
        await const MethodChannel('com.example.webwrap/native_click')
            .invokeMethod('tap', {'x': x, 'y': y});
        return;
      }
    } catch (e) {
      debugPrint('Tap: $e');
    }
    _controller.runJavaScript('window.__tvNav && window.__tvNav.select();');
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

    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.goBack) {
      _handleExitRequest();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyD) {
      _cycleUA();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.info) {
      _cycleFit();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyM || k == LogicalKeyboardKey.contextMenu) {
      _openSettings();
      return KeyEventResult.handled;
    }

    if (_isTvMode && _isYouTubeTvUrl(_currentUrl)) {
      if (k == LogicalKeyboardKey.arrowUp) {
        _sendTvKey('ArrowUp', 'ArrowUp', 38);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowDown) {
        _sendTvKey('ArrowDown', 'ArrowDown', 40);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowLeft) {
        _sendTvKey('ArrowLeft', 'ArrowLeft', 37);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowRight) {
        _sendTvKey('ArrowRight', 'ArrowRight', 39);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.select ||
          k == LogicalKeyboardKey.numpadEnter ||
          k == LogicalKeyboardKey.gameButtonA) {
        _sendTvKey('Enter', 'Enter', 13);
        return KeyEventResult.handled;
      }
    } else {
      if (k == LogicalKeyboardKey.arrowUp) {
        _controller.runJavaScript('window.__tvNav&&window.__tvNav.move("up");');
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowDown) {
        _controller.runJavaScript('window.__tvNav&&window.__tvNav.move("down");');
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowLeft) {
        _controller.runJavaScript('window.__tvNav&&window.__tvNav.move("left");');
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowRight) {
        _controller.runJavaScript('window.__tvNav&&window.__tvNav.move("right");');
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.select ||
          k == LogicalKeyboardKey.numpadEnter ||
          k == LogicalKeyboardKey.gameButtonA ||
          k == LogicalKeyboardKey.mediaPlayPause) {
        _trustedTap();
        return KeyEventResult.handled;
      }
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

  String _resolveStartUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.contains('youtube.com')) {
      if (_uaMode == 0) return 'https://www.youtube.com/tv';
      if (_uaMode == 1) return 'https://www.youtube.com/';
      if (_uaMode == 2) return 'https://m.youtube.com/';
    }
    return url;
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
          _injectEarlyPatch(url);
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
            _cache.cachePage(url, await _controller.getTitle() ?? 'Pagina');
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
                debugPrint('Blocked redirect: ${request.url}');
                return NavigationDecision.prevent;
              }
            }
          }
          return native;
        },
      ));

    await controller.setUserAgent(_currentUA);
    await controller.loadRequest(
        Uri.parse(_resolveStartUrl(widget.config.app.websiteUrl)));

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

  void _onDown(PointerDownEvent e) {
    if (e.position.dx < _edge && _canGoBack) {
      setState(() {
        _startPos = e.position;
        _dragging = false;
        _dragDist = 0;
      });
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (_startPos == null || !_canGoBack) return;
    final dx = e.position.dx - _startPos!.dx;
    if (dx > 10 && !_dragging) setState(() => _dragging = true);
    if (_dragging && dx > 0) {
      setState(
          () => _dragDist = dx.clamp(0.0, MediaQuery.of(context).size.width));
    }
  }

  void _onUp(PointerUpEvent e) {
    if (_startPos == null) return;
    final limit = MediaQuery.of(context).size.width * 0.3;
    if (_canGoBack && _dragging && _dragDist > limit) {
      _controller.goBack();
      _updateCanGoBack();
    }
    setState(() {
      _dragging = false;
      _dragDist = 0;
      _startPos = null;
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _connectivity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = MediaQuery.of(context).platformBrightness;
    final theme = widget.config.theme.getTheme(brightness);
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: theme.statusBarColor,
      statusBarIconBrightness: theme.statusBarBrightness,
      statusBarBrightness: theme.statusBarBrightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
    ));

    final opacity = _dragging
        ? 1.0 - (_dragDist / 800.0).clamp(0.0, 0.3).toDouble()
        : 1.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleExitRequest();
      },
      child: Scaffold(
        backgroundColor: theme.backgroundColor,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Focus(
                focusNode: _focusNode,
                autofocus: true,
                onKeyEvent: _onKey,
                child: Listener(
                  onPointerDown: _onDown,
                  onPointerMove: _onMove,
                  onPointerUp: _onUp,
                  child: Transform.scale(
                    scale: _dragging ? 1.0 - (_dragDist / 2000.0) : 1.0,
                    child: Opacity(
                      opacity: opacity,
                      child: ExcludeFocus(
                        child: WebViewWidget(controller: _controller),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 12,
                bottom: 12,
                child: SafeArea(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _pillButton(
                          icon: _uaIcon, label: _uaLabel, onTap: _cycleUA),
                      const SizedBox(width: 8),
                      _pillButton(
                          icon: _fitIcons[_fitMode],
                          label: _fitLabels[_fitMode],
                          onTap: _cycleFit),
                      if (_isYouTubeTvUrl(_currentUrl)) ...[
                        const SizedBox(width: 8),
                        _pillButton(
                            icon: Icons.settings,
                            label: 'Menu',
                            onTap: _openSettings),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pillButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
