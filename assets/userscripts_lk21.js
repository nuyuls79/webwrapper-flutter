/* Start lk21AdBlockV5.js */
(function () {
  if (window.__lk21AdBlockV5) return;
  window.__lk21AdBlockV5 = true;

  // ===== 1. Popup / dialog handling =====
  try {
    window.open = function (url) {
      try {
        if (!url) return null;
        var host = new URL(url, location.href).hostname.toLowerCase();
        var base = location.hostname.toLowerCase();
        if (host === base || host.endsWith('.' + base)) {
          location.href = url;
        }
      } catch (e) {}
      return null;
    };
  } catch (e) {}
  try { window.alert = function () {}; } catch (e) {}
  try { window.confirm = function () { return false; }; } catch (e) {}
  try { window.prompt = function () { return null; }; } catch (e) {}

  // ===== 2. Adblock =====
  var bad = /slot|gacor|maxwin|deposit|depo|togel|judi|casino|maduto|ratu89|sinar123|pentaslot|kaiko|rusia777|rusia|lkkk212|sbobet|promo|new member|bonus|scatter|mahjong|cuan|rtp|zeus|olympus|pragmatic|pgsoft|joker|toto/i;
  var playerSrc = /embed|player|stream|vidbolt|vidsrc|m3u8|mp4|watch|iframe/i;

  function hasBad(s) {
    return bad.test((s || '').toLowerCase());
  }

  function visible(el) {
    try {
      var r = el.getBoundingClientRect();
      if (r.width < 20 || r.height < 20) return false;
      var st = window.getComputedStyle(el);
      return st.display !== 'none' &&
             st.visibility !== 'hidden' &&
             parseFloat(st.opacity || '1') > 0.05;
    } catch (e) { return false; }
  }

  function hasVideo(el) {
    try { return !!(el.querySelector && el.querySelector('video')); } catch (e) { return false; }
  }

  function hide(el) {
    try {
      el.style.setProperty('display', 'none', 'important');
      el.style.setProperty('visibility', 'hidden', 'important');
      el.style.setProperty('opacity', '0', 'important');
      el.style.setProperty('pointer-events', 'none', 'important');
    } catch (e) {}
  }

  function inPlayer(el) {
    try {
      var p = el;
      for (var i = 0; i < 8 && p; i++) {
        var c = ((typeof p.className === 'string' ? p.className : '') + ' ' + (p.id || '')).toLowerCase();
        if (/player|video|embed|stream|watch|movie|film|vidbolt/.test(c)) return true;
        p = p.parentElement;
      }
    } catch (e) {}
    return false;
  }

  function iframeIsPlayer(el) {
    try {
      var src = (el.getAttribute('src') || '').toLowerCase();
      if (!src) return false;
      if (playerSrc.test(src)) return true;
      var host = '';
      try { host = new URL(src, location.href).hostname.toLowerCase(); } catch (e) {}
      var base = location.hostname.toLowerCase();
      if (host === base || host.endsWith('.' + base)) return true;
    } catch (e) {}
    return false;
  }

  function hasBigImageOrFrame(el) {
    try {
      var img = el.querySelector('img');
      if (img) {
        var ir = img.getBoundingClientRect();
        if (ir.width > 150 && ir.height > 150) return true;
      }
      var fr = el.querySelector('iframe');
      if (fr && !iframeIsPlayer(fr)) {
        var frr = fr.getBoundingClientRect();
        if (frr.width > 200 && frr.height > 150) return true;
      }
      var cv = el.querySelector('canvas,svg');
      if (cv) {
        var cr = cv.getBoundingClientRect();
        if (cr.width > 150 && cr.height > 150) return true;
      }
    } catch (e) {}
    return false;
  }

  function hasCloseBtn(el) {
    try {
      var all = el.querySelectorAll('button,a,span,div');
      for (var i = 0; i < Math.min(all.length, 40); i++) {
        var t = (all[i].innerText || all[i].textContent || '').trim().toLowerCase();
        var c = ((typeof all[i].className === 'string' ? all[i].className : '') + ' ' + (all[i].id || '')).toLowerCase();
        if (t === 'x' || t === '×' || t === 'close' || t === 'tutup' ||
            c.indexOf('close') !== -1 || c.indexOf('tutup') !== -1) {
          return true;
        }
      }
    } catch (e) {}
    return false;
  }

  function cleanAds() {
    try {
      var W = window.innerWidth || 1280;
      var H = window.innerHeight || 720;
      var els = document.querySelectorAll('*');
      for (var i = 0; i < els.length; i++) {
        var e = els[i];
        var tag = (e.tagName || '').toLowerCase();
        if (tag === 'html' || tag === 'body' || tag === 'video' || tag === 'source') continue;
        if (!visible(e) || hasVideo(e)) continue;

        var r = e.getBoundingClientRect();
        var st = window.getComputedStyle(e);
        var fixed = (st.position === 'fixed' || st.position === 'absolute');
        var z = parseInt(st.zIndex || '0', 10);
        var area = (r.width * r.height) / Math.max(1, W * H);

        var txt = (e.innerText || '').slice(0, 300);
        var attrs = '';
        try {
          attrs = (e.getAttribute('alt') || '') + ' ' +
                  (e.getAttribute('title') || '') + ' ' +
                  (e.getAttribute('aria-label') || '') + ' ' +
                  (e.getAttribute('src') || '') + ' ' +
                  (e.getAttribute('href') || '');
        } catch (e2) {}
        var html = '';
        try { html = (e.innerHTML || '').slice(0, 500); } catch (e2) {}

        if (hasBad(txt + ' ' + attrs + ' ' + html)) {
          hide(e);
          continue;
        }

        if (tag === 'iframe') {
          if (iframeIsPlayer(e)) continue;
          var ratio = r.width / Math.max(1, r.height);
          var playerish = inPlayer(e) && ratio > 1.2 && ratio < 2.2 && z < 500;
          if (!playerish && ((fixed && (area > 0.2 || z >= 100)) || area > 0.35)) {
            hide(e);
            continue;
          }
        }

        if (fixed && (area > 0.2 || z >= 500)) {
          if (inPlayer(e)) continue;
          var dark = (st.backgroundColor || '').indexOf('rgba(0, 0, 0') !== -1 ||
                     (st.backgroundColor || '').indexOf('rgb(0, 0, 0') !== -1;
          var bgImg = (st.backgroundImage || '').indexOf('url(') !== -1;
          var big = hasBigImageOrFrame(e) || bgImg;
          var close = hasCloseBtn(e);

          if ((big && (close || dark || z >= 500)) ||
              (close && area > 0.15) ||
              (dark && area > 0.5)) {
            hide(e);
            continue;
          }
        }
      }

      try {
        if (document.body && document.body.style.overflow === 'hidden') document.body.style.overflow = '';
        if (document.documentElement && document.documentElement.style.overflow === 'hidden') document.documentElement.style.overflow = '';
      } catch (e2) {}
    } catch (e) {}
  }

  // ===== 3. Remote / D-pad support =====
  function installFocusStyles() {
    try {
      if (document.getElementById('__remote_focus_css')) return;
      var st = document.createElement('style');
      st.id = '__remote_focus_css';
      st.textContent =
        'a:focus,button:focus,input:focus,select:focus,textarea:focus,' +
        '[tabindex]:focus,[role="button"]:focus{' +
        'outline:3px solid #ffffff !important;' +
        'outline-offset:2px !important;' +
        'box-shadow:0 0 0 4px rgba(255,255,255,0.35) !important;}' +
        'html{scroll-behavior:smooth;}';
      (document.head || document.documentElement).appendChild(st);
    } catch (e) {}
  }

  function markFocusable() {
    try {
      var sel = 'a,button,input,select,textarea,[onclick],[role="button"],' +
                '[class*="btn"],[class*="button"],[class*="item"],[class*="card"],[class*="menu"]';
      var els = document.querySelectorAll(sel);
      for (var i = 0; i < els.length; i++) {
        var el = els[i];
        if (!visible(el)) continue;
        if (hasBad((el.innerText || '') + ' ' + (el.getAttribute('alt') || ''))) continue;
        if (el.getAttribute('tabindex') === null) {
          el.setAttribute('tabindex', '0');
        }
      }
    } catch (e) {}
  }

  function isEditable(el) {
    try {
      var tag = (el.tagName || '').toLowerCase();
      if (tag === 'input' || tag === 'textarea' || tag === 'select') return true;
      if (el.isContentEditable) return true;
    } catch (e) {}
    return false;
  }

  function installRemoteKeys() {
    try {
      if (window.__remoteKeysInstalled) return;
      window.__remoteKeysInstalled = true;

      document.addEventListener('keydown', function (ev) {
        var k = ev.key || '';
        var code = ev.keyCode || 0;
        var isEnter = (k === 'Enter' || code === 13);
        var isSpace = (k === ' ' || code === 32);

        if (!isEnter && !isSpace) return;

        var el = document.activeElement;
        if (!el || el === document.body || el === document.documentElement) return;
        if (isEditable(el)) return; // biarkan input teks normal

        var tag = (el.tagName || '').toLowerCase();
        if (tag === 'a' || tag === 'button' || tag === 'input' ||
            tag === 'select' || tag === 'textarea') {
          // native handling sudah cukup
          return;
        }

        try {
          el.click();
          ev.preventDefault();
          ev.stopPropagation();
        } catch (e) {}
      }, true);
    } catch (e) {}
  }

  function focusFirstInteractive() {
    try {
      if (document.activeElement && document.activeElement !== document.body) return;
      var sel = 'a,button,[tabindex="0"],input,select,textarea';
      var els = document.querySelectorAll(sel);
      for (var i = 0; i < els.length; i++) {
        if (visible(els[i])) {
          els[i].focus();
          break;
        }
      }
    } catch (e) {}
  }

  // ===== 4. Loop =====
  function runAll() {
    cleanAds();
    markFocusable();
  }

  function start() {
    installFocusStyles();
    installRemoteKeys();
    runAll();
    focusFirstInteractive();

    try {
      new MutationObserver(function () {
        runAll();
      }).observe(document.documentElement, { childList: true, subtree: true });
    } catch (e) {}

    setInterval(runAll, 400);
    setTimeout(focusFirstInteractive, 1200);
    setTimeout(focusFirstInteractive, 2500);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
  start();
})();
/* End lk21AdBlockV5.js */
