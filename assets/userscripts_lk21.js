/* Start lk21AdBlockV2.js */
(function () {
  if (window.__lk21AdBlockV2) return;
  window.__lk21AdBlockV2 = true;

  try { window.open = function () { return null; }; } catch (e) {}
  try { window.alert = function () {}; } catch (e) {}

  var badWords = [
    'slot','gacor','maxwin','deposit','depo','togel','judi','casino',
    'maduto','ratu89','sinar123','pentaslot','kaiko','rusia777','rusia',
    'lkkk212','sbobet','promo','new member','bonus','scatter','mahjong',
    'cuan','rtp','zeus','olympus','pragmatic','pgsoft','joker'
  ];

  function hasBad(s) {
    s = (s || '').toLowerCase();
    for (var i = 0; i < badWords.length; i++) {
      if (s.indexOf(badWords[i]) !== -1) return true;
    }
    return false;
  }

  function isVisible(el) {
    try {
      var r = el.getBoundingClientRect();
      if (r.width < 20 || r.height < 20) return false;
      var st = window.getComputedStyle(el);
      return st.display !== 'none' && st.visibility !== 'hidden' &&
             parseFloat(st.opacity || '1') > 0.05;
    } catch (e) { return false; }
  }

  function containsVideo(el) {
    try {
      return !!el.querySelector('video');
    } catch (e) { return false; }
  }

  function attrText(el) {
    try {
      return (
        (el.getAttribute && (
          (el.getAttribute('alt') || '') + ' ' +
          (el.getAttribute('title') || '') + ' ' +
          (el.getAttribute('aria-label') || '') + ' ' +
          (el.getAttribute('src') || '') + ' ' +
          (el.getAttribute('href') || '')
        )) || ''
      );
    } catch (e) { return ''; }
  }

  function looksLikeCloseBtn(el) {
    try {
      var t = (el.innerText || el.textContent || '').trim().toLowerCase();
      if (t === 'x' || t === '×' || t === 'close' || t === 'tutup') return true;
      var c = ((typeof el.className === 'string' ? el.className : '') + ' ' + (el.id || '')).toLowerCase();
      if (c.indexOf('close') !== -1 || c.indexOf('tutup') !== -1) return true;
    } catch (e) {}
    return false;
  }

  function findModalRoot(el, W, H) {
    var p = el;
    var depth = 0;
    while (p && p.nodeType === 1 && depth++ < 10) {
      var tag = (p.tagName || '').toLowerCase();
      if (tag === 'body' || tag === 'html') break;
      if (containsVideo(p)) break;

      var r, st;
      try {
        r = p.getBoundingClientRect();
        st = window.getComputedStyle(p);
      } catch (e) { break; }

      var areaRatio = (r.width * r.height) / Math.max(1, W * H);
      var fixed = (st.position === 'fixed' || st.position === 'absolute');
      var z = parseInt(st.zIndex || '0', 10);

      if (fixed && (areaRatio > 0.18 || z >= 500)) {
        return p;
      }
      p = p.parentElement;
    }
    return el;
  }

  function hideEl(el) {
    try {
      el.style.setProperty('display', 'none', 'important');
      el.style.setProperty('visibility', 'hidden', 'important');
      el.style.setProperty('opacity', '0', 'important');
      el.style.setProperty('pointer-events', 'none', 'important');
    } catch (e) {}
  }

  function clean(root) {
    try {
      var W = window.innerWidth || 1280;
      var H = window.innerHeight || 720;
      var els = root.querySelectorAll ? root.querySelectorAll('*') : [];
      for (var i = 0; i < els.length; i++) {
        var e = els[i];
        var tag = (e.tagName || '').toLowerCase();
        if (tag === 'html' || tag === 'body' || tag === 'video' || tag === 'source') continue;
        if (!isVisible(e)) continue;
        if (containsVideo(e)) continue;

        var txt = (e.innerText || '').slice(0, 300);
        var html = (e.innerHTML || '').slice(0, 600).toLowerCase();
        var attrs = attrText(e);
        var combined = (txt + ' ' + attrs + ' ' + html).toLowerCase();

        var r = e.getBoundingClientRect();
        var st = window.getComputedStyle(e);
        var fixed = (st.position === 'fixed' || st.position === 'absolute');
        var z = parseInt(st.zIndex || '0', 10);
        var areaRatio = (r.width * r.height) / Math.max(1, W * H);

        // 1) Teks/atribut mengandung kata iklan judi
        if (hasBad(combined)) {
          var rootEl = findModalRoot(e, W, H);
          hideEl(rootEl);
          continue;
        }

        // 2) Overlay modal penuh / setengah layar + ada gambar besar atau tombol close
        if (fixed && (areaRatio > 0.2 || z >= 500)) {
          var bigImg = e.querySelector && e.querySelector('img');
          var imgOk = false;
          if (bigImg) {
            var ir = bigImg.getBoundingClientRect();
            if (ir.width > 150 && ir.height > 150) imgOk = true;
          }
          var closeBtn = false;
          if (e.querySelectorAll) {
            var btns = e.querySelectorAll('button, a, span, div');
            for (var b = 0; b < Math.min(btns.length, 30); b++) {
              if (looksLikeCloseBtn(btns[b])) { closeBtn = true; break; }
            }
          }
          var darkBg = (st.backgroundColor || '').indexOf('rgba(0, 0, 0') !== -1 ||
                       (st.backgroundColor || '').indexOf('rgb(0, 0, 0') !== -1;
          if ((imgOk && (closeBtn || darkBg || z >= 500)) ||
              (closeBtn && areaRatio > 0.15) ||
              (darkBg && areaRatio > 0.5)) {
            hideEl(e);
            continue;
          }
        }
      }

      // Pulihkan scroll kalau modal mengunci body
      try {
        if (document.body && document.body.style.overflow === 'hidden') {
          document.body.style.overflow = '';
        }
        if (document.documentElement && document.documentElement.style.overflow === 'hidden') {
          document.documentElement.style.overflow = '';
        }
      } catch (e2) {}
    } catch (e) {}
  }

  function start() {
    clean(document);
    var obs = new MutationObserver(function () { clean(document); });
    try {
      obs.observe(document.documentElement, { childList: true, subtree: true });
    } catch (e) {}
    setInterval(function () { clean(document); }, 200);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
  start();
})();
/* End lk21AdBlockV2.js */
