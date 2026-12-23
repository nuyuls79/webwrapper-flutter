import 'dart:async';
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
  final SiteConfig site;
  const WebViewScreen({super.key, required this.config, required this.site});
  @override
  State<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewScreen> {
  late final WebViewController _controller;
  late final ConnectivityService _connectivity;
  late final CacheService _cache;
  late final URLInterceptorService _interceptor;
  final FocusNode _focusNode = FocusNode();

  static const MethodChannel _nativeChannel =
      MethodChannel('com.example.webwrap/native_click');

  static const String _tvUA =
      'Mozilla/5.0 (Linux; Android 9; AFTMM Build/PS7233) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/70.0.3538.110 Safari/537.36';
  static const String _tvAltUA =
      'Mozilla/5.0 (Linux; Android 12; Amlogic S905X) AppleWebKit/537.36 (KHTML, like Gecko) Cobalt/25.0.0-gold (Generic/Android) Safari/537.36';
  static const String _defaultMobileUA =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  bool? _prevConn;
  bool _canGoBack = false;
  String? _userScriptCache;
  String _currentUrl = '';
  String _activeUA = _tvUA;
  int _retryCount = 0;

  bool _loading = true;
  bool _loadFailed = false;
  Timer? _loadTimer;
  Timer? _autoRetryTimer;

  static const int _bounceMs = 140;
  static const int _fastGapMs = 520;
  static const int _burstWindowMs = 1500;

  DateTime _lastBackAt = DateTime.fromMillisecondsSinceEpoch(0);
  final List<DateTime> _fastHits = [];
  Timer? _pendingBackTimer;
  bool _backExecuting = false;
  bool _exitDialogOpen = false;
  int _rootBackCount = 0;
  bool _allowPop = false;

  DateTime _lastOkAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _isTvMode => widget.site.isTv;

  bool _isYouTubeUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.endsWith('youtube.com') || host == 'youtu.be';
  }

  @override
  void initState() {
    super.initState();
    final ua = widget.site.userAgent.trim();
    _activeUA = ua.isNotEmpty
        ? ua
        : (_isTvMode ? _tvUA : _defaultMobileUA);

    _nativeChannel.setMethodCallHandler((call) async {
      if (call.method == 'onBackPressed') {
        _onSystemBack();
      }
      return null;
    });
    _applyDisplay();
    _initServices();
    _initWebView();
  }

  Future<void> _applyDisplay() async {
    if (_isTvMode) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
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

  void _startWatchdog() {
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 25), () {
      if (!mounted) return;
      if (_loading) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
        _scheduleAutoRetry();
      }
    });
  }

  void _scheduleAutoRetry() {
    _autoRetryTimer?.cancel();
    _autoRetryTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted) return;
      if (_loadFailed) _retryLoad();
    });
  }

  Future<void> _retryLoad() async {
    _autoRetryTimer?.cancel();
    _loadTimer?.cancel();
    if (_isTvMode) {
      _retryCount++;
      if (_retryCount == 2) _activeUA = _tvAltUA;
      if (_retryCount >= 4) {
        _retryCount = 0;
        _activeUA = _tvUA;
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    _startWatchdog();
    try {
      await _controller.setUserAgent(_activeUA);
      _cache.clearCache(_controller);
      await _controller.loadRequest(Uri.parse(widget.site.url));
    } catch (_) {}
  }

  Future<void> _injectEarlyPatch() async {
    if (!_isTvMode) {
      const js = r'''
(function(){
  if (window.__earlyPatchMobile) return;
  window.__earlyPatchMobile = true;
  try {
    window.open = function(url) {
      try {
        if (!url) return null;
        var host = new URL(url, location.href).hostname.toLowerCase();
        var base = location.hostname.toLowerCase();
        if (host === base || host.endsWith('.' + base)) {
          location.href = url;
        }
      } catch(e) {}
      return null;
    };
  } catch(e){}
  try { window.alert = function(){}; } catch(e){}
  try { window.confirm = function(){ return false; }; } catch(e){}
  try { window.prompt = function(){ return null; }; } catch(e){}
  try {
    var m = document.querySelector('meta[name="viewport"]');
    if (!m) {
      m = document.createElement('meta');
      m.name = 'viewport';
      (document.head || document.documentElement).appendChild(m);
    }
    if (!m.getAttribute('content')) {
      m.setAttribute('content', 'width=device-width, initial-scale=1.0');
    }
  } catch(e){}
})();
''';
      try {
        await _controller.runJavaScript(js);
      } catch (_) {}
      return;
    }

    final uaJson = jsonEncode(_activeUA);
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
    try {
      var fixViewport = function() {
        var m = document.querySelector('meta[name="viewport"]');
        if (!m) {
          m = document.createElement('meta');
          m.name = 'viewport';
          document.head.appendChild(m);
        }
        m.setAttribute('content', 'width=device-width, initial-scale=1.0');
      };
      fixViewport();
      setInterval(fixViewport, 1500);
    } catch(e){}
  }

  if (!window.__blackBgInstalled) {
    window.__blackBgInstalled = true;

    var installBlackCss = function() {
      try {
        var root = document.head || document.documentElement;
        if (!root) return;
        if (document.getElementById('webwrap-black-bg')) return;
        var st = document.createElement('style');
        st.id = 'webwrap-black-bg';
        st.innerHTML = `
          html, body, ytlr-app, #app, ytlr-main, ytlr-app-content {
            background-color: #000000 !important;
            background-image: none !important;
          }
          ytlr-splash-screen,
          ytlr-app-loading-screen,
          ytlr-logo-loading-screen,
          ytlr-boot-screen,
          ytlr-loading-screen,
          .ytLrSplashScreen,
          .ytLrLoadingScreen,
          .ytLrBootScreen,
          [class*="SplashScreen"],
          [class*="LoadingScreen"],
          [class*="BootScreen"],
          [id*="splash-screen"],
          [id*="loading-screen"],
          [id*="boot-screen"] {
            display: none !important;
            visibility: hidden !important;
            opacity: 0 !important;
            background: #000000 !important;
          }
        `;
        root.appendChild(st);
      } catch(e){}
    };

    var hideSplashDeep = function(root) {
      try {
        if (!root) return;
        var els = root.querySelectorAll ? root.querySelectorAll('*') : [];
        for (var i = 0; i < els.length; i++) {
          var e = els[i];
          var tag = (e.tagName || '').toLowerCase();
          var cls = (typeof e.className === 'string' ? e.className : '').toLowerCase();
          var id = (e.id || '').toLowerCase();
          var isSplash =
            tag.indexOf('splash') !== -1 ||
            tag.indexOf('loading-screen') !== -1 ||
            tag.indexOf('boot-screen') !== -1 ||
            cls.indexOf('splash') !== -1 ||
            cls.indexOf('loadingscreen') !== -1 ||
            cls.indexOf('bootscreen') !== -1 ||
            id.indexOf('splash-screen') !== -1 ||
            id.indexOf('loading-screen') !== -1 ||
            id.indexOf('boot-screen') !== -1;
          if (isSplash) {
            e.style.setProperty('display', 'none', 'important');
            e.style.setProperty('visibility', 'hidden', 'important');
            e.style.setProperty('opacity', '0', 'important');
          }
          if (e.shadowRoot) hideSplashDeep(e.shadowRoot);
        }
      } catch(e){}
    };

    var runHide = function() {
      installBlackCss();
      hideSplashDeep(document);
    };

    runHide();
    setInterval(runHide, 100);
    try {
      document.addEventListener('DOMContentLoaded', runHide);
      window.addEventListener('load', runHide);
    } catch(e){}
  }

  if (!window.__versionSpoofInstalled) {
    window.__versionSpoofInstalled = true;
    var VERSION_PREFIX = '25 (Amlogic, S905X, Android TV)/';
    var VERSION_RE = /^web_[0-9]{8}_[0-9]{2}_RC[0-9]+\$/i;

    function patchVersionText() {
      try {
        var walker = document.createTreeWalker(
          document.body, NodeFilter.SHOW_TEXT, null, false
        );
        var node;
        while ((node = walker.nextNode())) {
          var t = (node.nodeValue || '').trim();
          if (VERSION_RE.test(t)) {
            node.nodeValue = VERSION_PREFIX + t;
          }
        }
        var els = document.querySelectorAll('span, div, p, ytlr-settings-value, ytlr-about-version');
        for (var i = 0; i < els.length; i++) {
          var el = els[i];
          if (el.children.length === 0) {
            var it = (el.innerText || '').trim();
            if (VERSION_RE.test(it)) {
              el.innerText = VERSION_PREFIX + it;
            }
          }
        }
      } catch(e) {}
    }

    setInterval(patchVersionText, 1200);
    setTimeout(patchVersionText, 500);
  }

  if (!window.__tvBackState) {
    window.__tvBackState = function() {
      try {
        var hash = location.hash || '';
        var path = location.pathname || '';

        function visible(el) {
          try {
            var s = window.getComputedStyle(el);
            if (s.display === 'none' || s.visibility === 'hidden') return false;
            var op = parseFloat(s.opacity || '1');
            return op > 0.1;
          } catch(e) { return true; }
        }

        function deepActive() {
          var el = document.activeElement;
          while (el && el.shadowRoot && el.shadowRoot.activeElement) {
            el = el.shadowRoot.activeElement;
          }
          return el;
        }

        function deepText(root) {
          var out = [];
          (function walk(n) {
            if (!n) return;
            if (n.nodeType === 3) {
              var t = (n.nodeValue || '').trim();
              if (t) out.push(t.toLowerCase());
              return;
            }
            if (n.nodeType !== 1) return;
            if (!visible(n)) return;
            try {
              var a = n.getAttribute && (n.getAttribute('aria-label') || n.getAttribute('title'));
              if (a) out.push(a.toLowerCase());
            } catch(e) {}
            if (n.shadowRoot) {
              var sr = n.shadowRoot;
              for (var i = 0; i < sr.childNodes.length; i++) walk(sr.childNodes[i]);
            }
            for (var j = 0; j < n.childNodes.length; j++) walk(n.childNodes[j]);
          })(root);
          return out.join(' ');
        }

        function findGuideInShadows(root) {
          try {
            var all = root.querySelectorAll('*');
            for (var i = 0; i < all.length; i++) {
              var el = all[i];
              var tag = (el.tagName || '').toLowerCase();
              if (tag.indexOf('ytlr-guide') !== -1 ||
                  tag === 'ytlr-nav-guide' ||
                  tag === 'ytlr-multi-page-menu' ||
                  tag === 'ytlr-guide-entry-renderer') {
                var r = el.getBoundingClientRect();
                var st = window.getComputedStyle(el);
                if (r.width > 150 && r.height > 200 &&
                    st.display !== 'none' &&
                    st.visibility !== 'hidden' &&
                    parseFloat(st.opacity || '1') > 0.1) {
                  return true;
                }
              }
              if (el.shadowRoot) {
                if (findGuideInShadows(el.shadowRoot)) return true;
              }
            }
          } catch(e){}
          return false;
        }

        var hasVideo = false;
        var vids = document.querySelectorAll('video');
        for (var i = 0; i < vids.length; i++) {
          var v = vids[i];
          var r = v.getBoundingClientRect();
          var st = window.getComputedStyle(v);
          if (r.width > 50 && r.height > 50 &&
              st.display !== 'none' &&
              st.visibility !== 'hidden' &&
              parseFloat(st.opacity || '1') > 0.1) {
            hasVideo = true;
            break;
          }
        }

        var bodyText = deepText(document.body);

        var isLogin = bodyText.indexOf('selamat datang kembali') !== -1 ||
                      bodyText.indexOf('login dengan ponsel') !== -1 ||
                      bodyText.indexOf('sign in with your phone') !== -1;

        var labels = ['telusuri','beranda','shorts','subscription','koleksi','musik','film','game','berita','olahraga','setelan'];
        var labelCount = 0;
        for (var li = 0; li < labels.length; li++) {
          if (bodyText.indexOf(labels[li]) !== -1) labelCount++;
        }
        var sidebarByText = labelCount >= 8;

        var activeInSidebar = false;
        try {
          var da = deepActive();
          if (da) {
            var ar = da.getBoundingClientRect();
            var at = ((da.innerText || '') + ' ' +
                ((da.getAttribute && (da.getAttribute('aria-label') || da.getAttribute('title'))) || ''))
                .toLowerCase().trim();
            var menuExact = /^(beranda|home|telusuri|cari|search|shorts|subscription|langganan|koleksi|library|musik|music|film|movies|game|gaming|berita|news|olahraga|sports|setelan|settings|login|masuk)\$/;
            if (ar.left < 420 && ar.height < 120 && menuExact.test(at)) {
              activeInSidebar = true;
            }
          }
        } catch(e){}

        var guideByShadow = findGuideInShadows(document);

        var sidebarOpen = !isLogin &&
            (sidebarByText || activeInSidebar || guideByShadow);

        var isProfile = sidebarOpen;
        var isWatch = hasVideo || /[?&]v=/.test(hash) ||
            path.indexOf('/watch') !== -1;

        return JSON.stringify({
          hash: hash,
          path: path,
          hasVideo: hasVideo,
          sidebarOpen: sidebarOpen,
          sidebarByText: sidebarByText,
          activeInSidebar: activeInSidebar,
          guideByShadow: guideByShadow,
          labelCount: labelCount,
          hasGuide: sidebarOpen,
          isProfile: isProfile,
          isLogin: isLogin,
          isWatch: isWatch
        });
      } catch(e) {
        return JSON.stringify({error: '' + e});
      }
    };
  }
})();
''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<void> _injectPolyfillsAndUserScript() async {
    if (!_isTvMode) {
      final path = widget.site.userscript.trim();
      if (path.isEmpty) return;
      if (_userScriptCache == null) {
        try {
          _userScriptCache = await rootBundle.loadString(path);
        } catch (e) {
          debugPrint('Gagal membaca $path: $e');
          return;
        }
      }
      final wrapped = '''
(function(){
  if (window.__mobileSiteInjected) return;
  window.__mobileSiteInjected = true;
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
        debugPrint('Gagal menyuntikkan userscript mobile: $e');
      }
      return;
    }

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

  Future<void> _injectAll(String url) async {
    if (_isTvMode) {
      if (_isYouTubeUrl(url)) {
        await _injectPolyfillsAndUserScript();
      }
    } else {
      await _injectPolyfillsAndUserScript();
    }
  }

  Future<void> _sendNativeKey(int keyCode) async {
    try {
      final ok = await _nativeChannel.invokeMethod(
          'sendKey', {'keyCode': keyCode});
      if (ok == true) return;
    } catch (e) {
      debugPrint('Native key gagal: $e');
    }
  }

  Map<String, dynamic> _decodeJsMap(dynamic raw) {
    try {
      var str = raw.toString().trim();
      if (str.startsWith('"') && str.endsWith('"')) {
        str = jsonDecode(str) as String;
      }
      if (str.isEmpty || str == 'null') return {};
      final decoded = jsonDecode(str);
      if (decoded is Map<String, dynamic>) return decoded;
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> _getBackState() async {
    try {
      final raw = await _controller.runJavaScriptReturningResult(
          'window.__tvBackState ? window.__tvBackState() : "{}"');
      return _decodeJsMap(raw);
    } catch (_) {
      return {};
    }
  }

  Future<void> _showExitDialogSafe() async {
    if (_exitDialogOpen || !mounted) return;
    _exitDialogOpen = true;
    try {
      final res = await showDialog<bool>(
        context: context,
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
      if (res == true) {
        SystemNavigator.pop();
      }
    } finally {
      _exitDialogOpen = false;
    }
  }

  Future<void> _handleExitRequest() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      _updateCanGoBack();
      return;
    }
    await _showExitDialogSafe();
  }

  Future<void> _goBackToHome() async {
    if (!mounted) return;
    setState(() => _allowPop = true);
    await Future.delayed(Duration.zero);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleMobileBack() async {
    if (_backExecuting) return;
    _backExecuting = true;
    try {
      if (await _controller.canGoBack()) {
        await _controller.goBack();
        _updateCanGoBack();
        return;
      }
      await _goBackToHome();
    } finally {
      _backExecuting = false;
    }
  }

  void _onSystemBack() {
    final now = DateTime.now();
    final gap = now.difference(_lastBackAt).inMilliseconds;

    if (gap < _bounceMs) return;
    _lastBackAt = now;

    if (_exitDialogOpen) {
      if (mounted) {
        try {
          Navigator.of(context).pop(false);
        } catch (_) {}
      }
      return;
    }

    if (!_isTvMode) {
      _handleMobileBack();
      return;
    }

    if (gap <= _fastGapMs) {
      _fastHits.add(now);
    } else {
      _fastHits.clear();
    }

    _fastHits.removeWhere((t) =>
        now.difference(t) > const Duration(milliseconds: _burstWindowMs));

    if (_fastHits.length >= 3) {
      _fastHits.clear();
      _pendingBackTimer?.cancel();
      _pendingBackTimer = null;
      _showExitDialogSafe();
      return;
    }

    _pendingBackTimer?.cancel();
    _pendingBackTimer = Timer(const Duration(milliseconds: 180), () async {
      _pendingBackTimer = null;
      if (_exitDialogOpen) return;
      if (_fastHits.length >= 3) return;
      if (_backExecuting) return;

      _backExecuting = true;
      try {
        if (_isYouTubeUrl(_currentUrl)) {
          await _handleTvBack();
        } else {
          await _handleExitRequest();
        }
      } finally {
        _backExecuting = false;
      }
    });
  }

  Future<void> _handleTvBack() async {
    final before = await _getBackState();
    final wasWatch = before['isWatch'] == true || before['hasVideo'] == true;
    final wasSidebar = before['sidebarOpen'] == true;
    final wasLogin = before['isLogin'] == true;

    if (wasSidebar && !wasLogin) {
      await _showExitDialogSafe();
      return;
    }

    await _sendNativeKey(111);
    await Future.delayed(const Duration(milliseconds: 650));

    final after = await _getBackState();
    final nowWatch = after['isWatch'] == true || after['hasVideo'] == true;
    final nowSidebar = after['sidebarOpen'] == true && after['isLogin'] != true;

    if (wasWatch || nowWatch || nowSidebar) {
      _rootBackCount = 0;
      return;
    }

    _rootBackCount++;
    if (_rootBackCount >= 2) {
      _rootBackCount = 0;
      await _showExitDialogSafe();
    }
  }

  Future<void> _tapOk() async {
    final now = DateTime.now();
    if (now.difference(_lastOkAt) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastOkAt = now;
    await _sendNativeKey(23);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final k = event.logicalKey;

    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.browserBack ||
        k == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) _onSystemBack();
      return KeyEventResult.handled;
    }

    if (_loadFailed) {
      if (event is KeyDownEvent &&
          (k == LogicalKeyboardKey.enter ||
              k == LogicalKeyboardKey.select ||
              k == LogicalKeyboardKey.numpadEnter ||
              k == LogicalKeyboardKey.gameButtonA)) {
        _retryLoad();
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }

    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (k == LogicalKeyboardKey.arrowUp) {
        _sendNativeKey(19);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowDown) {
        _sendNativeKey(20);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowLeft) {
        _sendNativeKey(21);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowRight) {
        _sendNativeKey(22);
        return KeyEventResult.handled;
      }
    }

    if (event is KeyDownEvent) {
      if (k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.select ||
          k == LogicalKeyboardKey.numpadEnter ||
          k == LogicalKeyboardKey.gameButtonA) {
        _tapOk();
        return KeyEventResult.handled;
      }

      if (k == LogicalKeyboardKey.mediaPlayPause) {
        _sendNativeKey(85);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.mediaPlay) {
        _sendNativeKey(126);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.mediaPause) {
        _sendNativeKey(127);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.mediaFastForward) {
        _sendNativeKey(90);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.mediaRewind) {
        _sendNativeKey(89);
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

    if (widget.config.webview.clearCookiesOnStart && _isTvMode) {
      await WebViewCookieManager().clearCookies();
    }

    final baseUri = Uri.tryParse(widget.site.url);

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
          _rootBackCount = 0;
          _fastHits.clear();
          _cache.saveLastUrl(url);
          _injectEarlyPatch();
          if (mounted) {
            setState(() {
              _loading = true;
              _loadFailed = false;
            });
          }
          _startWatchdog();
        },
        onUrlChange: (UrlChange change) {
          final url = change.url;
          if (url != null) {
            _currentUrl = url;
            _rootBackCount = 0;
            if (_isTvMode && _isYouTubeUrl(url)) {
              _controller.runJavaScript(
                  "window.dispatchEvent(new HashChangeEvent('hashchange'));");
            }
          }
        },
        onPageFinished: (String url) async {
          _currentUrl = url;
          _loadTimer?.cancel();
          _autoRetryTimer?.cancel();
          if (_isTvMode) _retryCount = 0;
          if (mounted) {
            setState(() {
              _loading = false;
              _loadFailed = false;
            });
          }
          _updateCanGoBack();
          await _injectEarlyPatch();
          await _injectAll(url);
          try {
            _cache.cachePage(url, await _controller.getTitle() ?? 'TV');
          } catch (_) {}
        },
        onWebResourceError: (WebResourceError error) {
          if (error.isForMainFrame ?? false) {
            if (error.errorCode != -999) {
              debugPrint('WV: ${error.description}');
              _loadTimer?.cancel();
              if (mounted && _loading) {
                setState(() {
                  _loading = false;
                  _loadFailed = true;
                });
                _scheduleAutoRetry();
              }
            }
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
              if (_isTvMode) {
                if (!_isAllowedHost(target, base)) {
                  return NavigationDecision.prevent;
                }
              } else {
                if (base != null &&
                    !(target == base || target.endsWith('.$base'))) {
                  return NavigationDecision.prevent;
                }
              }
            }
          }
          return native;
        },
      ));

    if (!_isTvMode) {
      final path = widget.site.userscript.trim();
      if (path.isNotEmpty) {
        try {
          _userScriptCache = await rootBundle.loadString(path);
        } catch (e) {
          debugPrint('Gagal preload $path: $e');
        }
      }
    }

    await controller.setUserAgent(_activeUA);
    await controller.loadRequest(Uri.parse(widget.site.url));

    if (widget.config.webview.clearCacheOnStart && _isTvMode) {
      _cache.clearCache(controller);
    } else {
      _cache.enableWebViewCache(controller);
    }

    _controller = controller;
    _startWatchdog();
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
    _loadTimer?.cancel();
    _autoRetryTimer?.cancel();
    _pendingBackTimer?.cancel();
    _nativeChannel.setMethodCallHandler(null);
    _focusNode.dispose();
    _connectivity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        _onSystemBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            SizedBox.expand(
              child: Focus(
                focusNode: _focusNode,
                autofocus: true,
                onKeyEvent: _onKey,
                child: ExcludeFocus(
                  child: WebViewWidget(controller: _controller),
                ),
              ),
            ),
            if (_loading)
              const Positioned.fill(
                child: ColoredBox(color: Colors.black),
              ),
            if (_loadFailed)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Gagal memuat ${widget.site.name}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 18),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Tekan OK pada remote atau tunggu beberapa saat untuk mencoba lagi',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
