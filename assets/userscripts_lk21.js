/* Start lk21AdBlock.js */
(function () {
  if (window.__lk21AdBlock) return;
  window.__lk21AdBlock = true;

  try {
    window.open = function () { return null; };
  } catch (e) {}

  var badWords = [
    'slot','gacor','maxwin','deposit','depo','togel','judi',
    'maduto','ratu89','sinar123','pentaslot','kaiko','rusia777',
    'lkkk212','sbobet','promo','new member'
  ];

  function isBad(t) {
    t = (t || '').toLowerCase();
    for (var i = 0; i < badWords.length; i++) {
      if (t.indexOf(badWords[i]) !== -1) return true;
    }
    return false;
  }

  function clean(root) {
    try {
      var els = root.querySelectorAll ? root.querySelectorAll('*') : [];
      for (var i = 0; i < els.length; i++) {
        var e = els[i];
        var tag = (e.tagName || '').toLowerCase();
        if (tag === 'video' || tag === 'source') continue;

        var txt = (e.innerText || '').slice(0, 300);
        var html = (e.innerHTML || '').slice(0, 500).toLowerCase();
        var st = window.getComputedStyle(e);
        var r = e.getBoundingClientRect();

        var isOverlay =
          (st.position === 'fixed' || st.position === 'absolute') &&
          parseInt(st.zIndex || '0', 10) >= 999 &&
          r.width > 150 && r.height > 100 &&
          !e.querySelector('video') &&
          tag !== 'iframe';

        if (isBad(txt) || (isOverlay && (isBad(html) || html.indexOf('slot') !== -1))) {
          e.style.setProperty('display', 'none', 'important');
          e.style.setProperty('visibility', 'hidden', 'important');
          e.style.setProperty('pointer-events', 'none', 'important');
        }
      }
    } catch (e) {}
  }

  setInterval(function () { clean(document); }, 500);
  document.addEventListener('DOMContentLoaded', function () { clean(document); });
})();
/* End lk21AdBlock.js */
