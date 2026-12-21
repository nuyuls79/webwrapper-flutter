import 'dart:convert';
import 'package:flutter/foundation.dart';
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

  Future<void> _applyFit() async {
    final css = _fitMode == 0
        ? 'video{object-fit:contain!important;max-width:100vw!important;max-height:100vh!important;}iframe{object-fit:contain!important;}'
        : _fitMode == 1
            ? 'video{object-fit:cover!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;}iframe{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;object-fit:cover!important;}.player,.video-player,.jwplayer,.video-js,#player,#video-player{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;}'
            : 'video{object-fit:fill!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;}iframe{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;object-fit:fill!important;}.player,.video-player,.jwplayer,.video-js,#player,#video-player{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;}';
    final js =
        '(function(){var id="webwrap-fit-style";var old=document.getElementById(id);if(old)old.remove();var s=document.createElement("style");s.id=id;s.innerHTML=${jsonEncode(css)};document.head.appendChild(s);})();';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<void> _injectAll() async {
    const js = r'''
(function() {
  if (!window.__adBlockActive) {
    window.__adBlockActive = true;

    // Popup palsu agar timer iklan situs tetap lanjut ke video
    window.open = function(url) {
      return {
        closed: false,
        focus: function() {},
        blur: function() {},
        close: function() { this.closed = true; },
        location: { href: '', replace: function() {}, assign: function() {} },
        document: { open: function() {}, write: function() {}, close: function() {} }
      };
    };
    window.alert = function() {};
    window.confirm = function() { return false; };

    // JANGAN blokir klik sembarang link yang dibutuhkan player.
    setInterval(function() {
      var sels = [
        'iframe[src*="doubleclick"]',
        'iframe[src*="exoclick"]',
        'iframe[src*="popunder"]',
        'ins.adsbygoogle',
        'div[id*="google_ads"]'
      ];
      sels.forEach(function(s) {
        try { document.querySelectorAll(s).forEach(function(el) { el.remove(); }); } catch(e) {}
      });
      // Pastikan iframe player mengizinkan autoplay
      try {
        document.querySelectorAll('iframe').forEach(function(f) {
          var allow = f.getAttribute('allow') || '';
          if (allow.indexOf('autoplay') === -1) {
            f.setAttribute('allow', (allow + '; autoplay; encrypted-media; fullscreen; picture-in-picture').trim());
          }
        });
      } catch(e) {}
    }, 1000);
  }

  function getFocusable() {
    var sel = 'a[href],button,video,[tabindex],[role="button"],[onclick],.btn';
    return Array.prototype.slice.call(document.querySelectorAll(sel)).filter(function(el) {
      // Jangan pilih progress bar/range agar OK tidak memunculkan preview 41:46
      if (el.tagName === 'INPUT') return false;
      var r = el.getBoundingClientRect();
      var s = window.getComputedStyle(el);
      return r.width > 10 && r.height > 10 &&
             s.display != 'none' &&
             s.visibility != 'hidden' &&
             s.opacity != '0';
    }).sort(function(a, b) {
      var re = /play|putar|tonton|resume|lanjut/i;
      var aText = (a.innerText || '') + ' ' + (a.getAttribute('aria-label') || '') + ' ' + (a.title || '') + ' ' + (a.className || '');
      var bText = (b.innerText || '') + ' ' + (b.getAttribute('aria-label') || '') + ' ' + (b.title || '') + ' ' + (b.className || '');
      return (re.test(bText) ? 1 : 0) - (re.test(aText) ? 1 : 0);
    });
  }

  function forcePlay() {
    var videos = Array.prototype.slice.call(document.querySelectorAll('video'));
    var video = videos.find(function(v) {
      return v.offsetWidth > 50 || v.readyState > 0 || v.currentSrc;
    }) || videos[0];

    if (video) {
      // Tampilkan video di lapisan paling depan
      video.style.setProperty('z-index', '2147483647', 'important');
      video.style.setProperty('position', 'relative', 'important');
      video.style.setProperty('opacity', '1', 'important');
      video.style.setProperty('visibility', 'visible', 'important');
      video.style.setProperty('display', 'block', 'important');
      video.setAttribute('playsinline', 'true');
      video.setAttribute('webkit-playsinline', 'true');
      video.setAttribute('preload', 'auto');
      video.controls = true;

      // Coba play; jika ditolak, mute dulu lalu unmute
      var p = video.play();
      if (p && p.catch) {
        p.catch(function() {
          video.muted = true;
          var p2 = video.play();
          if (p2 && p2.then) {
            p2.then(function() {
              setTimeout(function() { video.muted = false; }, 300);
            }).catch(function() {});
          }
        });
      }

      // Hilangkan poster/overlay penutup saat video sudah jalan
      setTimeout(function() {
        if (!video.paused) {
          document.querySelectorAll('.vds-poster,.vds-play-button,.poster,.player-overlay').forEach(function(el) {
            el.style.pointerEvents = 'none';
            el.style.opacity = '0';
            el.style.visibility = 'hidden';
          });
        }
      }, 600);
      return true;
    }

    // Jika tidak ada elemen video langsung, klik tombol Play khusus
    var playBtn = document.querySelector(
      'button.vds-play-button,button[aria-label*="Play" i],[data-testid="play-button"],.play-button,.vjs-big-play-button,.jw-display-icon-display,button[title*="Play" i]'
    );
    if (playBtn) {
      playBtn.click();
      return true;
    }
    return false;
  }

  function move(dir) {
    var list = getFocusable();
    if (!list.length) {
      if (dir == 'up') window.scrollBy({top:-200,behavior:'smooth'});
      if (dir == 'down') window.scrollBy({top:200,behavior:'smooth'});
      if (dir == 'left') window.scrollBy({left:-200,behavior:'smooth'});
      if (dir == 'right') window.scrollBy({left:200,behavior:'smooth'});
      return;
    }
    var cur = document.activeElement;
    if (!cur || list.indexOf(cur) == -1) {
      list[0].focus();
      list[0].scrollIntoView({block:'center',behavior:'smooth'});
      return;
    }
    var cr = cur.getBoundingClientRect();
    var cx = cr.left + cr.width / 2;
    var cy = cr.top + cr.height / 2;
    var best = null;
    var bestScore = 1e9;
    list.forEach(function(el) {
      if (el == cur) return;
      var r = el.getBoundingClientRect();
      var x = r.left + r.width / 2;
      var y = r.top + r.height / 2;
      var dx = x - cx;
      var dy = y - cy;
      var ok = false;
      if (dir == 'down' && dy > 10 && Math.abs(dx) < Math.abs(dy) * 2.5) ok = true;
      if (dir == 'up' && dy < -10 && Math.abs(dx) < Math.abs(dy) * 2.5) ok = true;
      if (dir == 'right' && dx > 10 && Math.abs(dy) < Math.abs(dx) * 2.5) ok = true;
      if (dir == 'left' && dx < -10 && Math.abs(dy) < Math.abs(dx) * 2.5) ok = true;
      if (ok) {
        var d = Math.sqrt(dx*dx + dy*dy);
        if (d < bestScore) { bestScore = d; best = el; }
      }
    });
    if (best) {
      best.focus();
      best.scrollIntoView({block:'center',inline:'center',behavior:'smooth'});
    } else {
      if (dir == 'up') window.scrollBy({top:-200,behavior:'smooth'});
      if (dir == 'down') window.scrollBy({top:200,behavior:'smooth'});
      if (dir == 'left') window.scrollBy({left:-200,behavior:'smooth'});
      if (dir == 'right') window.scrollBy({left:200,behavior:'smooth'});
    }
  }

  function select() {
    if (forcePlay()) return;
    var el = document.activeElement;
    if (!el || el == document.body) {
      var list = getFocusable();
      if (list.length) el = list[0];
    }
    if (el) { try { el.click(); } catch(e) {} }
  }

  function getActiveCenter() {
    var el = document.activeElement;
    if (!el || el == document.body || el.tagName === 'INPUT') return null;
    var r = el.getBoundingClientRect();
    if (r.width <= 0 || r.height <= 0) return null;
    return {x: r.left + r.width / 2, y: r.top + r.height / 2};
  }

  window.__tvNav = {
    move: move,
    select: select,
    forcePlay: forcePlay,
    getFocusable: getFocusable,
    getActiveCenter: getActiveCenter
  };
})();
''';
    try {
      await _controller.runJavaScript(js);
      await _applyFit();
    } catch (e) {
      debugPrint('Inject error: $e');
    }
  }

  Future<void> _trustedTap() async {
    // Pertama coba paksa video tampil/putar
    try {
      await _controller.runJavaScript(
          '(function(){if(window.__tvNav&&window.__tvNav.forcePlay){window.__tvNav.forcePlay();return true;}return false;})();');
    } catch (_) {}

    try {
      final raw = await _controller.runJavaScriptReturningResult(
        'JSON.stringify(window.__tvNav && window.__tvNav.getActiveCenter ? window.__tvNav.getActiveCenter() : null)',
      );
      var str = raw.toString().trim();
      if (str.startsWith('"') && str.endsWith('"')) {
        try {
          str = jsonDecode(str) as String;
        } catch (_) {}
      }
      if (str.isNotEmpty && str != 'null' && str != '""') {
        final map = jsonDecode(str) as Map<String, dynamic>;
        final dpr = MediaQuery.of(context).devicePixelRatio;
        final size = MediaQuery.of(context).size;
        final x = ((map['x'] as num).toDouble() * dpr)
            .clamp(0.0, size.width * dpr);
        final y = ((map['y'] as num).toDouble() * dpr)
            .clamp(0.0, size.height * dpr);
        await const MethodChannel('com.example.webwrap/native_click')
            .invokeMethod('tap', {'x': x, 'y': y});
        return;
      }
    } catch (e) {
      debugPrint('Native tap fallback: $e');
    }
    _controller.runJavaScript('window.__tvNav && window.__tvNav.select();');
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.keyF ||
        k == LogicalKeyboardKey.contextMenu ||
        k == LogicalKeyboardKey.info) {
      _cycleFit();
      return KeyEventResult.handled;
    }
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
      _controller
          .runJavaScript('window.__tvNav&&window.__tvNav.move("right");');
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
    return KeyEventResult.ignored;
  }

  void _initWebView() {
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
      AndroidWebViewController.enableDebugging(kDebugMode);
      (controller.platform as AndroidWebViewController)
          .setMediaPlaybackRequiresUserGesture(
        !widget.config.webview.allowMediaPlayback,
      );
    }

    final cookieManager = WebViewCookieManager();
    if (widget.config.webview.clearCookiesOnStart) {
      cookieManager.clearCookies();
    }

    final baseUri = Uri.tryParse(widget.config.app.websiteUrl);

    controller
      ..setJavaScriptMode(widget.config.webview.enableJavascript
          ? JavaScriptMode.unrestricted
          : JavaScriptMode.disabled)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (int progress) {},
        onPageStarted: (String url) => _cache.saveLastUrl(url),
        onPageFinished: (String url) async {
          _updateCanGoBack();
          await _injectAll();
          try {
            final title =
                await _controller.getTitle() ?? 'Pagina senza titolo';
            _cache.cachePage(url, title);
          } catch (_) {}
        },
        onWebResourceError: (WebResourceError error) {
          if ((error.isForMainFrame ?? false) && error.errorCode != -999) {
            debugPrint('WebView error: ${error.description}');
          }
        },
        onHttpError: (HttpResponseError error) {
          debugPrint('HTTP error: ${error.response?.statusCode}');
        },
        onNavigationRequest: (NavigationRequest request) {
          final native = _interceptor.handleNavigationRequest(request.url);
          if (native == NavigationDecision.prevent) {
            return NavigationDecision.prevent;
          }
          if (request.isMainFrame && baseUri != null) {
            final uri = Uri.tryParse(request.url);
            if (uri != null &&
                (uri.scheme == 'http' || uri.scheme == 'https')) {
              final target = uri.host
                  .replaceFirst(RegExp(r'^www\.'), '')
                  .toLowerCase();
              final base = baseUri.host
                  .replaceFirst(RegExp(r'^www\.'), '')
                  .toLowerCase();
              final ok = target == base || target.endsWith('.$base');
              if (!ok) {
                debugPrint('Blocked redirect: ${request.url}');
                return NavigationDecision.prevent;
              }
            }
          }
          return native;
        },
      ))
      ..loadRequest(Uri.parse(widget.config.app.websiteUrl));

    if (widget.config.webview.userAgent != null) {
      controller.setUserAgent(widget.config.webview.userAgent);
    }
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
    if (mounted && can != _canGoBack) {
      setState(() => _canGoBack = can);
    }
  }

  Future<bool> _goBack() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      _updateCanGoBack();
      return false;
    }
    return true;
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
    if (_canGoBack && _dragging && _dragDist > limit) _goBack();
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
        final exit = await _goBack();
        if (exit && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: theme.backgroundColor,
        body: SafeArea(
          bottom: fal
