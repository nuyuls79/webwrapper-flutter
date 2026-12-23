/* Start lk21AdBlockV4.js */
(function () {
  if (window.__lk21AdBlockV4) return;
  window.__lk21AdBlockV4 = true;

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

  function clean() {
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

  function start() {
    clean();
    try {
      new MutationObserver(function () { clean(); })
        .observe(document.documentElement, { childList: true, subtree: true });
    } catch (e) {}
    setInterval(clean, 150);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
  start();
})();
/* End lk21AdBlockV4.js */
