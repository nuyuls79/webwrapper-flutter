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

/// Fullscreen WebView with gesture navigation + TV D-Pad + Fit Screen mode
class WebViewScreen extends StatefulWidget {
  final AppConfig config;

  const WebViewScreen({
    super.key,
    required this.config,
  });

  @override
  State<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewScreen> {
  late final WebViewController _webViewController;
  late final ConnectivityService _connectivityService;
  late final CacheService _cacheService;
  late final URLInterceptorService _urlInterceptorService;

  // Focus untuk menangkap tombol remote / D-Pad
  final FocusNode _focusNode = FocusNode();

  // Connectivity tracking
  bool? _previousConnectionState;

  // Gesture navigation state
  bool _canGoBack = false;
  Offset? _startPosition;
  double _dragDistance = 0.0;
  bool _isDragging = false;
  static const double _edgeThreshold = 20.0;

  // Fit screen mode: 0 = Fit/Contain, 1 = Penuh/Cover, 2 = Stretch/Fill
  int _fitMode = 0;
  static const List<String> _fitLabels = [
    'Fit',
    'Penuh',
    'Stretch',
  ];
  static const List<IconData> _fitIcons = [
    Icons.fit_screen,
    Icons.fullscreen,
    Icons.aspect_ratio,
  ];

  @override
  void initState() {
    super.initState();
    _initializeServices();
    _initializeWebView();
  }

  /// Initialize services
  void _initializeServices() {
    _connectivityService = ConnectivityService();
    _cacheService = CacheService();
    _urlInterceptorService = URLInterceptorService(
      nativeUrlPrefixes: widget.config.nativeUrlHandlers,
    );

    _connectivityService.initialize();
    _connectivityService.connectionStatus.listen((isConnected) {
      if (!mounted) return;

      if (_previousConnectionState == null) {
        _previousConnectionState = isConnected;
        return;
      }

      if (_previousConnectionState != isConnected) {
        if (!isConnected) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Sei offline'),
              duration: Duration(seconds: 3),
              behavior: SnackBarBehavior.floating,
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Connessione ripristinata'),
              duration: Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          _webViewController.reload();
        }

        _previousConnectionState = isConnected;
      }
    });
  }

  /// Ganti mode layar Fit dan terapkan ke halaman WebView
  Future<void> _cycleFitMode() async {
    setState(() {
      _fitMode = (_fitMode + 1) % 3;
    });
    await _applyFitMode();
  }

  /// Terapkan CSS mode Fit ke elemen video/iframe
  Future<void> _applyFitMode() async {
    final mode = _fitMode;
    final js = '''
      (function() {
        var styleId = 'webwrap-fit-style';
        var old = document.getElementById(styleId);
        if (old) old.remove();

        var style = document.createElement('style');
        style.id = styleId;

        if ($mode === 0) {
          style.innerHTML = `
            video {
              object-fit: contain !important;
              max-width: 100vw !important;
              max-height: 100vh !important;
            }
            iframe {
              object-fit: contain !important;
            }
          `;
        } else if ($mode === 1) {
          style.innerHTML = `
            video {
              object-fit: cover !important;
              width: 100vw !important;
              height: 100vh !important;
              max-width: none !important;
              max-height: none !important;
            }
            iframe {
              width: 100vw !important;
              height: 100vh !important;
              max-width: none !important;
              max-height: none !important;
              object-fit: cover !important;
            }
            .player, .video-player, .jwplayer, .video-js, #player, #video-player {
              width: 100vw !important;
              height: 100vh !important;
              max-width: none !important;
              max-height: none !important;
            }
          `;
        } else {
          style.innerHTML = `
            video {
              object-fit: fill !important;
              width: 100vw !important;
              height: 100vh !important;
              max-width: none !important;
              max-height: none !important;
            }
            iframe {
              width: 100vw !important;
              height: 100vh !important;
              max-width: none !important;
              max-height: none !important;
              object-fit: fill !important;
            }
            .player, .video-player, .jwplayer, .video-js, #player, #video-player {
              width: 100vw !important;
              height: 100vh !important;
              max-width: none !important;
              max-height: none !important;
            }
          `;
        }

        document.head.appendChild(style);
      })();
    ''';
    try {
      await _webViewController.runJavaScript(js);
    } catch (e) {
      debugPrint('Gagal menerapkan mode Fit: $e');
    }
  }

  /// Inject JavaScript AdBlock + navigasi D-Pad + Fake Popup
  Future<void> _injectScripts() async {
    const js = r'''
      (function() {
        if (window.__adBlockActive) return;
        window.__adBlockActive = true;

        // ================= 1. ADBLOCK & FAKE POPUP =================
        // Kembalikan objek jendela palsu agar skrip iklan 2 detik situs tetap lanjut ke video
        window.open = function(url) {
          return {
            closed: false,
            focus: function() {},
            blur: function() {},
            close: function() { this.closed = true; },
            location: {
              href: '',
              replace: function() {},
              assign: function() {}
            },
            document: {
              open: function() {},
              write: function() {},
              close: function() {}
            }
          };
        };
        window.alert = function() {};
        window.confirm = function() { return false; };

        document.addEventListener('click', function(e) {
          var el = e.target;
          while (el && el.tagName !== 'A') { el = el.parentElement; }
          if (el && el.href) {
            try {
              var url = new URL(el.href, window.location.href);
              if (url.protocol === 'http:' || url.protocol === 'https:') {
                if (!url.hostname.includes('cinevar.cc')) {
                  e.preventDefault();
                  e.stopPropagation();
                  return false;
                }
              }
            } catch(err) {}
          }
        }, true);

        setInterval(function() {
          var adSelectors = [
            'iframe[src*="ads"]',
            'iframe[src*="adservice"]',
            'iframe[src*="doubleclick"]',
            'iframe[src*="exoclick"]',
            'iframe[src*="propeller"]',
            'iframe[src*="popunder"]',
            'ins.adsbygoogle',
            'div[id*="google_ads"]',
            'div[class*="ad-overlay"]',
            'div[class*="popunder"]'
          ];
          adSelectors.forEach(function(sel) {
            try {
              document.querySelectorAll(sel).forEach(function(el) {
                el.remove();
              });
            } catch(err) {}
          });
        }, 1000);

        // ================= 2. TV / DPAD NAVIGATION =================
        if (!window.__tvNavReady) {
          window.__tvNavReady = true;

          var style = document.createElement('style');
          style.innerHTML = `
            :focus {
              outline: 3px solid #00e5ff !important;
              outline-offset: 3px !important;
              border-radius: 6px !important;
            }
          `;
          document.head.appendChild(style);

          function getFocusable() {
            var selector = 'a[href], button, input, select, textarea, video, [tabindex], [role="button"], [onclick], .btn';
            return Array.from(document.querySelectorAll(selector)).filter(function(el) {
              var rect = el.getBoundingClientRect();
              var st = window.getComputedStyle(el);
              return rect.width > 10 && rect.height > 10 &&
                     st.display !== 'none' &&
                     st.visibility !== 'hidden' &&
                     st.opacity !== '0';
            });
          }

          function move(dir) {
            var focusables = getFocusable();
            if (focusables.length === 0) {
              if (dir === 'up') window.scrollBy({top: -200, behavior: 'smooth'});
              if (dir === 'down') window.scrollBy({top: 200, behavior: 'smooth'});
              if (dir === 'left') window.scrollBy({left: -200, behavior: 'smooth'});
              if (dir === 'right') window.scrollBy({left: 200, behavior: 'smooth'});
              return;
            }

            var current = document.activeElement;
            if (!current || focusables.indexOf(current) === -1) {
              focusables[0].focus();
              focusables[0].scrollIntoView({block: 'center', behavior: 'smooth'});
              return;
            }

            var cRect = current.getBoundingClientRect();
            var cx = cRect.left + cRect.width / 2;
            var cy = cRect.top + cRect.height / 2;

            var best = null;
            var bestScore = Infinity;

            for (var i = 0; i < focusables.length; i++) {
              var el = focusables[i];
              if (el === current) continue;
              var r = el.getBoundingClientRect();
              var x = r.left + r.width / 2;
              var y = r.top + r.height / 2;
              var dx = x - cx;
              var dy = y - cy;

              var valid = false;
              if (dir === 'down' && dy > 10 && Math.abs(dx) < Math.abs(dy) * 2.5) valid = true;
              if (dir === 'up' && dy < -10 && Math.abs(dx) < Math.abs(dy) * 2.5) valid = true;
              if (dir === 'right' && dx > 10 && Math.abs(dy) < Math.abs(dx) * 2.5) valid = true;
              if (dir === 'left' && dx < -10 && Math.abs(dy) < Math.abs(dx) * 2.5) valid = true;

              if (valid) {
                var score = Math.sqrt(dx * dx + dy * dy);
                if (score < bestScore) {
                  bestScore = score;
                  best = el;
                }
              }
            }

            if (best) {
              best.focus();
              best.scrollIntoView({block: 'center', inline: 'center', behavior: 'smooth'});
            } else {
              if (dir === 'up') window.scrollBy({top: -200, behavior: 'smooth'});
              if (dir === 'down') window.scrollBy({top: 200, behavior: 'smooth'});
              if (dir === 'left') window.scrollBy({left: -200, behavior: 'smooth'});
              if (dir === 'right') window.scrollBy({left: 200, behavior: 'smooth'});
            }
          }

          function select() {
            var el = document.activeElement;
            if (!el || el === document.body) {
              var f = getFocusable();
              if (f.length > 0) el = f[0];
            }
            if (el) {
              try {
                el.click();
              } catch(e) {}
            }
          }

          function getActiveCenter() {
            var el = document.activeElement;
            if (!el || el === document.body) return null;
            var r = el.getBoundingClientRect();
            if (r.width <= 0 || r.height <= 0) return null;
            return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
          }

          window.__tvNav = {
            move: move,
            select: select,
            getFocusable: getFocusable,
            getActiveCenter: getActiveCenter
          };
        }
      })();
    ''';
    try {
      await _webViewController.runJavaScript(js);
      await _applyFitMode();
    } catch (e) {
      debugPrint('Gagal menyuntikkan skrip: $e');
    }
  }

  /// Kirim sentuhan asli Android (MotionEvent) ke elemen yang sedang fokus
  Future<void> _performTrustedTap() async {
    try {
      final raw = await _webViewController.runJavaScriptReturningResult(
        'JSON.stringify(window.__tvNav && window.__tvNav.getActiveCenter ? window.__tvNav.getActiveCenter() : null)',
      );
      final str = raw.toString().trim();
      if (str != 'null' && str.isNotEmpty && str != '""') {
        final cleaned = (str.startsWith('"') && str.endsWith('"'))
            ? jsonDecode(str) as String
            : str;
        if (cleaned != 'null') {
          final map = jsonDecode(cleaned) as Map<String, dynamic>;
          final dpr = MediaQuery.of(context).devicePixelRatio;
          final x = (map['x'] as num).toDouble() * dpr;
          final y = (map['y'] as num).toDouble() * dpr;

          await const MethodChannel('com.example.webwrap/native_click')
              .invokeMethod('tap', {'x': x, 'y': y});
          return;
        }
      }
    } catch (e) {
      debugPrint('Native tap gagal, fallback ke JS: $e');
    }

    _webViewController.runJavaScript(
        'window.__tvNav && window.__tvNav.select();');
  }

  /// Menangani tombol remote / D-Pad
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;

    // Tombol khusus remote untuk ganti mode Fit (F / Menu / Info)
    if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info) {
      _cycleFitMode();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("up");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("down");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("left");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("right");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      _performTrustedTap();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  /// Initialize WebView
  void _initializeWebView() {
    late final PlatformWebViewControllerCreationParams params;

    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback:
            widget.config.webview.allowInlineMediaPlayback,
        mediaTypesRequiringUserAction:
            widget.config.webview.allowMediaPlayback
                ? const <PlaybackMediaTypes>{}
                : {
                    PlaybackMediaTypes.audio,
                    PlaybackMediaTypes.video,
                  },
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
      ..setJavaScriptMode(
        widget.config.webview.enableJavascript
            ? JavaScriptMode.unrestricted
            : JavaScriptMode.disabled,
      )
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (int progress) {},
          onPageStarted: (String url) {
            _cacheService.saveLastUrl(url);
          },
          onPageFinished: (String url) async {
            _updateCanGoBack();
            await _injectScripts();

            try {
              final title =
                  await _webViewController.getTitle() ?? 'Pagina senza titolo';
              _cacheService.cachePage(url, title);
            } catch (e) {
              // Silently fail
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame ?? false) {
              if (error.errorCode == -999) return;
              debugPrint('WebView Error: ${error.description}');
            }
          },
          onHttpError: (HttpResponseError error) {
            debugPrint('HTTP Error: ${error.response?.statusCode}');
          },
          onNavigationRequest: (NavigationRequest request) {
            final nativeDecision =
                _urlInterceptorService.handleNavigationRequest(request.url);
            if (nativeDecision == NavigationDecision.prevent) {
              return NavigationDecision.prevent;
            }

            if (request.isMainFrame && baseUri != null) {
              final uri = Uri.tryParse(request.url);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https')) {
                final targetHost = uri.host
                    .replaceFirst(RegExp(r'^www\.'), '')
                    .toLowerCase();
                final baseHost = baseUri.host
                    .replaceFirst(RegExp(r'^www\.'), '')
                    .toLowerCase();

                final isAllowed = targetHost == baseHost ||
                    targetHost.endsWith('.$baseHost');

                if (!isAllowed) {
                  debugPrint('Bloccato redirect: ${request.url}');
                  return NavigationDecision.prevent;
                }
              }
            }

            return nativeDecision;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.config.app.websiteUrl));

    if (widget.config.webview.userAgent != null) {
      controller.setUserAgent(widget.config.webview.userAgent);
    }

    if (widget.config.webview.clearCacheOnStart) {
      _cacheService.clearCache(controller);
    } else {
      _cacheService.enableWebViewCache(controller);
    }

    _webViewController = controller;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _updateCanGoBack() async {
    final canGoBack = await _webViewController.canGoBack();
    if (mounted && canGoBack != _canGoBack) {
      setState(() {
        _canGoBack = canGoBack;
      });
    }
  }

  Future<bool> _handleBackNavigation() async {
    if (await _webViewController.canGoBack()) {
      await _webViewController.goBack();
      _updateCanGoB            var dx = x - cx;
              var dy = y - cy;

              var valid = false;
              if (dir === 'down' && dy > 10 && Math.abs(dx) < Math.abs(dy) * 2.5) valid = true;
              if (dir === 'up' && dy < -10 && Math.abs(dx) < Math.abs(dy) * 2.5) valid = true;
              if (dir === 'right' && dx > 10 && Math.abs(dy) < Math.abs(dx) * 2.5) valid = true;
              if (dir === 'left' && dx < -10 && Math.abs(dy) < Math.abs(dx) * 2.5) valid = true;

              if (valid) {
                var score = Math.sqrt(dx * dx + dy * dy);
                if (score < bestScore) {
                  bestScore = score;
                  best = el;
                }
              }
            }

            if (best) {
              best.focus();
              best.scrollIntoView({block: 'center', inline: 'center', behavior: 'smooth'});
            } else {
              if (dir === 'up') window.scrollBy({top: -200, behavior: 'smooth'});
              if (dir === 'down') window.scrollBy({top: 200, behavior: 'smooth'});
              if (dir === 'left') window.scrollBy({left: -200, behavior: 'smooth'});
              if (dir === 'right') window.scrollBy({left: 200, behavior: 'smooth'});
            }
          }

          function select() {
            var el = document.activeElement;
            if (!el || el === document.body) {
              var f = getFocusable();
              if (f.length > 0) el = f[0];
            }
            if (el) {
              try {
                el.click();
              } catch(e) {}
            }
          }

          window.__tvNav = {
            move: move,
            select: select,
            getFocusable: getFocusable
          };
        }
      })();
    ''';
    try {
      await _webViewController.runJavaScript(js);
      await _applyFitMode();
    } catch (e) {
      debugPrint('Gagal menyuntikkan skrip: $e');
    }
  }

  /// Menangani tombol remote / D-Pad
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;

    // Tombol khusus remote untuk ganti mode Fit (F / Menu / Info)
    if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info) {
      _cycleFitMode();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("up");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("down");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("left");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.move("right");');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      _webViewController.runJavaScript(
          'window.__tvNav && window.__tvNav.select();');
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  /// Initialize WebView
  void _initializeWebView() {
    late final PlatformWebViewControllerCreationParams params;

    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback:
            widget.config.webview.allowInlineMediaPlayback,
        mediaTypesRequiringUserAction:
            widget.config.webview.allowMediaPlayback
                ? const <PlaybackMediaTypes>{}
                : {
                    PlaybackMediaTypes.audio,
                    PlaybackMediaTypes.video,
                  },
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
      ..setJavaScriptMode(
        widget.config.webview.enableJavascript
            ? JavaScriptMode.unrestricted
            : JavaScriptMode.disabled,
      )
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (int progress) {},
          onPageStarted: (String url) {
            _cacheService.saveLastUrl(url);
          },
          onPageFinished: (String url) async {
            _updateCanGoBack();
            await _injectScripts();

            try {
              final title =
                  await _webViewController.getTitle() ?? 'Pagina senza titolo';
              _cacheService.cachePage(url, title);
            } catch (e) {
              // Silently fail
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame ?? false) {
              if (error.errorCode == -999) return;
              debugPrint('WebView Error: ${error.description}');
            }
          },
          onHttpError: (HttpResponseError error) {
            debugPrint('HTTP Error: ${error.response?.statusCode}');
          },
          onNavigationRequest: (NavigationRequest request) {
            final nativeDecision =
                _urlInterceptorService.handleNavigationRequest(request.url);
            if (nativeDecision == NavigationDecision.prevent) {
              return NavigationDecision.prevent;
            }

            if (request.isMainFrame && baseUri != null) {
              final uri = Uri.tryParse(request.url);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https')) {
                final targetHost = uri.host
                    .replaceFirst(RegExp(r'^www\.'), '')
                    .toLowerCase();
                final baseHost = baseUri.host
                    .replaceFirst(RegExp(r'^www\.'), '')
                    .toLowerCase();

                final isAllowed = targetHost == baseHost ||
                    targetHost.endsWith('.$baseHost');

                if (!isAllowed) {
                  debugPrint('Bloccato redirect: ${request.url}');
                  return NavigationDecision.prevent;
                }
              }
            }

            return nativeDecision;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.config.app.websiteUrl));

    if (widget.config.webview.userAgent != null) {
      controller.setUserAgent(widget.config.webview.userAgent);
    }

    if (widget.config.webview.clearCacheOnStart) {
      _cacheService.clearCache(controller);
    } else {
      _cacheService.enableWebViewCache(controller);
    }

    _webViewController = controller;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _updateCanGoBack() async {
    final canGoBack = await _webViewController.canGoBack();
    if (mounted && canGoBack != _canGoBack) {
      setState(() {
        _canGoBack = canGoBack;
      });
    }
  }

  Future<bool> _handleBackNavigation() async {
    if (await _webViewController.canGoBack()) {
      await _webViewController.goBack();
      _updateCanGoBack();
      return false;
    }
    return true;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (event.position.dx < _edgeThreshold && _canGoBack) {
      setState(() {
        _startPosition = event.position;
        _isDragging = false;
        _dragDistance = 0.0;
      });
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_startPosition == null || !_canGoBack) return;

    final dx = event.position.dx - _startPosition!.dx;

    if (dx > 10 && !_isDragging) {
      setState(() {
        _isDragging = true;
      });
    }

    if (_isDragging && dx > 0) {
      setState(() {
        _dragDistance = dx.clamp(0.0, MediaQuery.of(context).size.width);
      });
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (_startPosition == null) return;

    final threshold = MediaQuery.of(context).size.width * 0.3;

    if (_canGoBack && _isDragging && _dragDistance > threshold) {
      _handleBackNavigation();
    }

    setState(() {
      _isDragging = false;
      _dragDistance = 0.0;
      _startPosition = null;
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _connectivityService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentBrightness = MediaQuery.of(context).platformBrightness;
    final currentTheme = widget.config.theme.getTheme(currentBrightness);

    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: currentTheme.statusBarColor,
        statusBarIconBrightness: currentTheme.statusBarBrightness,
        statusBarBrightness: currentTheme.statusBarBrightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark,
      ),
    );

    final double dragOpacity = _isDragging
        ? 1.0 - (_dragDistance / 800.0).clamp(0.0, 0.3).toDouble()
        : 1.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldPop = await _handleBackNavigation();
        if (shouldPop && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: currentTheme.backgroundColor,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Focus(
                focusNode: _focusNode,
                autofocus: true,
                onKeyEvent: _onKeyEvent,
                child: Listener(
                  onPointerDown: _handlePointerDown,
                  onPointerMove: _handlePointerMove,
                  onPointerUp: _handlePointerUp,
                  child: Transform.scale(
                    scale: _isDragging ? 1.0 - (_dragDistance / 2000.0) : 1.0,
                    child: Opacity(
                      opacity: dragOpacity,
                      child: ExcludeFocus(
                        child: WebViewWidget(controller: _webViewController),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: SafeArea(
                  child: Material(
                    color: Colors.black.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(24),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: _cycleFitMode,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _fitIcons[_fitMode],
                              color: Colors.white,
                              size: 20,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _fitLabels[_fitMode],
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
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
