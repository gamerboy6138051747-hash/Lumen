// Lumen UI layer, injected at document-start after window.__lumenConfig.
// Themes, app-banner removal, native tab bar bridge, full-screen reels and
// their controls, tab swipes, focus mode, long-press share, pinch-to-zoom,
// DM keyboard polish and haptics.
(function () {
  'use strict';
  if (!/(^|\.)instagram\.com$/.test(location.hostname)) return;
  if (window.__lumenUI) return;
  window.__lumenUI = true;

  var root = document.documentElement;
  var cfg = window.__lumenConfig || {};
  var active = true;
  var query = location.search;

  // feeder: the hidden page that feeds the native reels player.
  // quiet: helper pages (likes, share/comment sheets) that never play sound.
  function flag(name, key) {
    var on = new RegExp('[?&]' + name + '=1').test(query);
    try {
      if (on) sessionStorage.setItem(key, '1');
      else on = sessionStorage.getItem(key) === '1';
    } catch (e) {}
    return on;
  }
  var feeder = flag('lumen_feeder', '__lumen_feeder');
  var quiet = feeder || flag('lumen_quiet', '__lumen_quiet');

  function post(msg) {
    try { window.webkit.messageHandlers.lumen.postMessage(msg); } catch (e) {}
  }

  // ---------------------------------------------------------------
  // Settings from the native side (theme, accent, focus, card feed).
  // ---------------------------------------------------------------
  function applyConfig(c) {
    cfg = c || {};
    root.classList.add('lumen');
    root.classList.toggle('lumen-focus', !!cfg.focus);
    root.classList.toggle('lumen-cards', cfg.cards !== false);
    root.classList.toggle('lumen-override', cfg.theme === 'override');
    root.style.setProperty('--lumen-accent', cfg.accent || '124, 107, 255');
    root.style.setProperty('--lumen-accent-2', cfg.accent2 || '167, 155, 255');
  }
  applyConfig(cfg);
  window.__lumenApply = function (c) {
    applyConfig(c);
    markSuggested();
    routeCheck(true);
  };

  // Tracking: drop Instagram's logging beacons (requests are also
  // blocked natively by a content rule list).
  if (cfg.block !== false && navigator.sendBeacon) {
    var LOG = /\/logging|\/ajax\/bz|\/ajax\/qm|falco|logging_client_events/;
    var beacon = navigator.sendBeacon.bind(navigator);
    navigator.sendBeacon = function (url, data) {
      if (LOG.test(String(url))) return true;
      return beacon(url, data);
    };
  }

  // Helper pages never play anything themselves.
  if (quiet) {
    document.addEventListener('play', function (e) {
      try { e.target.muted = true; e.target.pause(); } catch (x) {}
    }, true);
  }

  // ---------------------------------------------------------------
  // Theme
  // ---------------------------------------------------------------
  var CSS = [
    ':root { color-scheme: dark !important; }',
    ':root, .__ig-dark-mode, .__ig-light-mode {',
    '  --ig-primary-background: 0, 0, 0 !important;',
    '  --ig-secondary-background: 14, 14, 18 !important;',
    '  --ig-elevated-background: 20, 19, 28 !important;',
    '  --ig-highlight-background: 28, 26, 40 !important;',
    '  --ig-banner-background: 14, 14, 18 !important;',
    '  --ig-primary-button: var(--lumen-accent) !important;',
    '  --ig-primary-button-hover: var(--lumen-accent) !important;',
    '  --ig-link: var(--lumen-accent-2) !important;',
    '  --ig-focus-stroke: var(--lumen-accent) !important;',
    '  --ig-separator: 36, 34, 50 !important;',
    '  --ig-elevated-separator: 36, 34, 50 !important;',
    '}',
    'html, body { background: #000 !important; -webkit-tap-highlight-color: transparent; }',
    'body, body *:not(svg):not(path) { font-family: ui-rounded, -apple-system, system-ui, sans-serif !important; }',
    'img, video { -webkit-touch-callout: none; -webkit-user-select: none; user-select: none; }',
    '::-webkit-scrollbar { display: none; }',
    '.lumen-hide { display: none !important; }',
    '.lumen-igbar { opacity: 0 !important; pointer-events: none !important; }',
    'html.lumen-focus a[href="/reels/"], html.lumen-focus a[href^="/explore"] { display: none !important; }',
    'html.lumen-focus .lumen-suggested { display: none !important; }',
    'html.lumen-cards main article { border-radius: 18px !important; overflow: hidden !important;',
    '  margin: 10px 8px 14px !important; background: rgba(255, 255, 255, 0.035) !important;',
    '  border: 0.5px solid rgba(var(--lumen-accent), 0.16) !important; }',
    // Override theme: charcoal, condensed type, bracketed cut-corner cards.
    'html.lumen-override, html.lumen-override .__ig-dark-mode, html.lumen-override .__ig-light-mode {',
    '  --ig-primary-background: 12, 14, 16 !important;',
    '  --ig-secondary-background: 22, 25, 28 !important;',
    '  --ig-elevated-background: 27, 30, 34 !important;',
    '  --ig-highlight-background: 34, 38, 43 !important;',
    '  --ig-banner-background: 22, 25, 28 !important;',
    '  --ig-separator: 46, 52, 58 !important;',
    '  --ig-elevated-separator: 46, 52, 58 !important;',
    '  --ig-secondary-text: 150, 160, 168 !important;',
    '}',
    'html.lumen-override, html.lumen-override body { background: #0c0e10 !important; }',
    'html.lumen-override body, html.lumen-override body *:not(svg):not(path) {',
    '  font-family: "LumenRaj", "Avenir Next Condensed", -apple-system, sans-serif !important; }',
    'html.lumen-override h1, html.lumen-override h2 { font-family: "LumenRaj", "Avenir Next Condensed", sans-serif !important;',
    '  text-transform: uppercase; letter-spacing: 0.04em; }',
    'html.lumen-override.lumen-cards main article { border-radius: 0 !important; background: rgba(255, 255, 255, 0.025) !important;',
    '  border: 1px solid rgba(var(--lumen-accent), 0.3) !important;',
    '  clip-path: polygon(12px 0, 100% 0, 100% calc(100% - 12px), calc(100% - 12px) 100%, 0 100%, 0 12px); }',
    // Instagram's own reels, in Lumen's style.
    'html.lumen-reels, html.lumen-reels body { background: #000 !important; }',
    // A soft fade behind the clock and battery while the reel runs under them.
    'html.lumen-reels body::before { content: ""; position: fixed; top: 0; left: 0; right: 0; height: 120px;',
    '  z-index: 2147483000; pointer-events: none; background: linear-gradient(rgba(0, 0, 0, 0.5), rgba(0, 0, 0, 0)); }',
    // No stray text cursor over the video (comment and share sheets keep theirs).
    'html.lumen-reels, html.lumen-reels * { caret-color: transparent; }',
    'html.lumen-reels [role="dialog"], html.lumen-reels [role="dialog"] * { caret-color: auto; }',
    // Full-screen reels: Instagram's reel list and each reel stretch to the
    // whole screen; tall videos fill it edge to edge.
    'html.lumen-reels .lumen-igbar { display: none !important; }',
    '.lumen-rs { position: fixed !important; top: 0 !important; left: 0 !important; right: 0 !important;',
    '  bottom: auto !important; height: var(--lumen-h) !important; max-height: none !important; z-index: 1; }',
    '.lumen-fit-h { height: var(--lumen-h) !important; min-height: var(--lumen-h) !important; max-height: none !important; }',
    'video.lumen-cover { object-fit: cover !important; }',
    // Reel controls: auto-scroll and save at the top left, pause hint in the middle.
    '#lumen-reelbar { position: fixed; top: calc(var(--lumen-top, 50px) + 6px); left: 14px; z-index: 2147483001; display: flex; gap: 10px; }',
    '#lumen-reelbar button { -webkit-appearance: none; appearance: none; border: 0; margin: 0; padding: 0; width: 40px; height: 40px;',
    '  border-radius: 50%; display: flex; align-items: center; justify-content: center; color: #fff; background: rgba(0, 0, 0, 0.32);',
    '  -webkit-backdrop-filter: blur(14px); backdrop-filter: blur(14px); box-shadow: 0 2px 10px rgba(0, 0, 0, 0.3);',
    '  transition: background-color .2s ease, transform .15s ease; }',
    '#lumen-reelbar button:active { transform: scale(0.9); }',
    // While a share or comment sheet is open, Lumen's reel buttons and the
    // clock fade step aside so nothing covers the sheet.
    'html.lumen-sheet #lumen-reelbar, html.lumen-sheet.lumen-reels body::before { display: none !important; }',
    '#lumen-reelbar svg { filter: drop-shadow(0 1px 2px rgba(0, 0, 0, 0.5)); }',
    // "Add to story" next to a post's share button.
    '.lumen-tostory, .lumen-savepost { display: inline-flex; align-items: center; justify-content: center; padding: 8px; color: inherit;',
    '  cursor: pointer; -webkit-tap-highlight-color: transparent; background: none; border: 0; }',
    '.lumen-tostory:active, .lumen-savepost:active { transform: scale(0.88); }',
    '#lumen-reelbar.auto-on button[data-k="auto"] { background: rgb(var(--lumen-accent)); }',
    'html.lumen-override #lumen-reelbar button { border-radius: 0; border: 1px solid rgba(var(--lumen-accent), 0.6); }',
    '#lumen-pausehint { position: fixed; left: 50%; top: 50%; width: 76px; height: 76px; margin: -38px 0 0 -38px; z-index: 2147483001;',
    '  border-radius: 50%; background: rgba(0, 0, 0, 0.4); color: #fff; display: flex; align-items: center; justify-content: center;',
    '  pointer-events: none; opacity: 0; -webkit-backdrop-filter: blur(10px); backdrop-filter: blur(10px); }',
    'html.lumen-override #lumen-pausehint { border-radius: 0; border: 1px solid rgba(var(--lumen-accent), 0.6); }',
    '#lumen-pausehint.on { animation: lumenHint .75s ease both; }',
    '@keyframes lumenHint { 0% { opacity: 0; transform: scale(.8); } 20% { opacity: 1; transform: scale(1); }',
    '  70% { opacity: 1; transform: scale(1); } 100% { opacity: 0; transform: scale(1.05); } }',
    'html.lumen-reels svg[aria-label] { filter: drop-shadow(0 1px 3px rgba(0, 0, 0, 0.6)); }',
    'html.lumen-reels svg[aria-label="Unlike"], html.lumen-reels svg[aria-label="Unlike"] path,',
    '  html.lumen-reels svg[aria-label="Remove"], html.lumen-reels svg[aria-label="Remove"] path {',
    '  color: rgb(var(--lumen-accent-2)) !important; fill: rgb(var(--lumen-accent-2)) !important; }',
    'html.lumen-reels span { text-shadow: 0 1px 3px rgba(0, 0, 0, 0.55); }',
    'html.lumen-override.lumen-reels a[href^="/"] span { text-transform: uppercase; letter-spacing: 0.05em; }',
    // Frosted Instagram header and soft page entrances.
    '.lumen-topbar, .lumen-topbar > div, .lumen-topbar > div > div { background-color: transparent !important; }',
    '.lumen-topbar { background: rgba(0, 0, 0, 0.6) !important; -webkit-backdrop-filter: blur(22px) saturate(1.7) !important;',
    '  backdrop-filter: blur(22px) saturate(1.7) !important; border-bottom: 0.5px solid rgba(255, 255, 255, 0.07) !important; }',
    'html.lumen-override .lumen-topbar { background: rgba(12, 14, 16, 0.7) !important;',
    '  border-bottom: 1px solid rgba(var(--lumen-accent), 0.25) !important; }',
    '@keyframes lumenIn { from { opacity: 0.45; } to { opacity: 1; } }',
    '.lumen-enter { animation: lumenIn .18s ease-out both; }',
    'html, body { transition: background-color .3s ease; }',
    '#lumen-progress { position: fixed; top: 0; left: 0; right: 0; height: 2px; z-index: 2147483647;',
    '  pointer-events: none; background: rgb(var(--lumen-accent)); box-shadow: 0 0 8px rgba(var(--lumen-accent), 0.8);',
    '  transform-origin: 0 50%; transform: scaleX(0); opacity: 0; }',
    '#lumen-progress.run { opacity: 1; transform: scaleX(0.85); transition: transform 1.6s cubic-bezier(.1, .7, .2, 1), opacity .1s; }',
    '#lumen-progress.done { opacity: 0; transform: scaleX(1); transition: transform .2s ease-out, opacity .3s ease .15s; }',
    '#lumen-toast { position: fixed; left: 50%; bottom: 100px; z-index: 2147483647; pointer-events: none;',
    '  transform: translate(-50%, 10px); opacity: 0; transition: opacity .2s ease, transform .25s ease;',
    '  background: rgba(20, 19, 28, 0.92); color: #fff; padding: 10px 16px; border-radius: 999px;',
    '  font: 600 14px ui-rounded, -apple-system, system-ui, sans-serif; white-space: nowrap;',
    '  border: 0.5px solid rgba(var(--lumen-accent), 0.45); -webkit-backdrop-filter: blur(16px); }',
    'html.lumen-override #lumen-toast { border-radius: 0; background: rgba(18, 21, 24, 0.95);',
    '  border: 1px solid rgba(var(--lumen-accent), 0.6); text-transform: uppercase; letter-spacing: 0.06em; }',
    '#lumen-toast.on { opacity: 1; transform: translate(-50%, 0); }'
  ].join('\n');

  function ensureStyle() {
    if (document.getElementById('lumen-style')) return;
    var s = document.createElement('style');
    s.id = 'lumen-style';
    s.textContent = CSS;
    (document.head || root).appendChild(s);
  }
  ensureStyle();

  // Viewport: real device width, no zoom-on-input, edge-to-edge.
  var VIEWPORT = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
  function fixViewport() {
    var m = document.querySelector('meta[name="viewport"]');
    if (!m && document.head) {
      m = document.createElement('meta');
      m.name = 'viewport';
      document.head.appendChild(m);
    }
    if (m && m.content !== VIEWPORT) m.content = VIEWPORT;
  }

  // Toast
  window.__lumenToast = function (text) {
    var el = document.getElementById('lumen-toast');
    if (!el) {
      el = document.createElement('div');
      el.id = 'lumen-toast';
      (document.body || root).appendChild(el);
    }
    el.textContent = text;
    requestAnimationFrame(function () { el.classList.add('on'); });
    clearTimeout(el.__t);
    el.__t = setTimeout(function () { el.classList.remove('on'); }, 1800);
  };

  // Page-load indicator: a thin accent line while Instagram loads a page.
  var prog = null, progRunning = false, progSettle = null, progCap = null;
  function startProgress() {
    if (!document.body) return;
    if (!prog) { prog = document.createElement('div'); prog.id = 'lumen-progress'; }
    if (!prog.isConnected) document.body.appendChild(prog);
    prog.className = '';
    void prog.offsetWidth;
    prog.className = 'run';
    progRunning = true;
    clearTimeout(progSettle);
    clearTimeout(progCap);
    progCap = setTimeout(finishProgress, 4000);
  }
  function finishProgress() {
    progRunning = false;
    clearTimeout(progSettle);
    clearTimeout(progCap);
    if (prog) prog.className = 'done';
  }

  // Helpers
  function fixedAncestor(el) {
    for (var n = el, d = 0; n && n !== document.body && d < 20; n = n.parentElement, d++) {
      var pos = getComputedStyle(n).position;
      if (pos === 'fixed' || pos === 'sticky') return n;
    }
    return null;
  }
  function label(el) {
    return ((el.textContent || '').trim() || el.getAttribute('aria-label') || '').trim();
  }
  function mediaAt(x, y) {
    var els = document.elementsFromPoint(x, y);
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (el.tagName !== 'IMG' && el.tagName !== 'VIDEO') continue;
      var r = el.getBoundingClientRect();
      if (r.width >= 120 && r.height >= 120) return el;
    }
    return null;
  }
  function bestFromSrcset(img) {
    var best = img.currentSrc || img.src, bestW = 0;
    var ss = img.getAttribute('srcset');
    if (ss) {
      ss.split(',').forEach(function (part) {
        var bits = part.trim().split(/\s+/);
        var w = parseInt(bits[1], 10) || 0;
        if (w > bestW) { bestW = w; best = bits[0]; }
      });
    }
    return best;
  }
  function scrollParent(el) {
    for (var n = el; n && n !== document.body; n = n.parentElement) {
      var s = getComputedStyle(n);
      if (/(auto|scroll)/.test(s.overflowY) && n.scrollHeight > n.clientHeight + 10) return n;
    }
    return document.scrollingElement || root;
  }

  // ---------------------------------------------------------------
  // "Use the app" / "Open app" banners and pop-ups
  // ---------------------------------------------------------------
  var APP_TEXT = /^(use the app|use app|open app|open the app|open instagram|get the app|get instagram|switch to the app|see this post in the app|continue in app|open in app)$/i;
  var APP_HREF = /apps\.apple\.com|itunes\.apple\.com|app\.link|^instagram:/i;
  var DISMISS = /^(not now|cancel|close|continue on web|stay on web|continue in browser)$/i;
  var checked = new WeakSet();

  function hideAppPrompts() {
    var nodes = document.querySelectorAll('a, button, [role="button"], [role="link"]');
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (checked.has(el)) continue;
      checked.add(el);
      var t = label(el);
      if (t.length > 40) continue;
      var href = el.getAttribute('href') || '';
      if (!APP_TEXT.test(t) && !APP_HREF.test(href)) continue;
      var box = fixedAncestor(el);
      if (box && box.offsetHeight < 140 &&
          box.querySelectorAll('a, button, [role="button"]').length <= 2) {
        box.classList.add('lumen-hide');
      } else {
        el.classList.add('lumen-hide');
      }
    }
    var dialogs = document.querySelectorAll('[role="dialog"]');
    for (var j = 0; j < dialogs.length; j++) {
      var dlg = dialogs[j];
      if (dlg.classList.contains('lumen-hide')) continue;
      // App pop-ups are short. A comment or share sheet that happens to
      // mention "the app" must never be closed.
      if ((dlg.textContent || '').length > 500 || dlg.querySelector('textarea, input, [contenteditable="true"]')) continue;
      if (!/(in the app|open instagram|get the app|use the app|open app|turn on notifications|save your login info|add instagram to your home screen)/i.test(dlg.textContent || '')) continue;
      var btns = dlg.querySelectorAll('button, [role="button"]');
      var dismissed = false;
      for (var k = 0; k < btns.length && !dismissed; k++) {
        if (DISMISS.test(label(btns[k]))) { btns[k].click(); dismissed = true; }
      }
      if (!dismissed) {
        (fixedAncestor(dlg) || dlg).classList.add('lumen-hide');
        if (document.body) document.body.style.removeProperty('overflow');
        root.style.removeProperty('overflow');
      }
    }
  }

  // Reels: Instagram's own reels page, in Lumen's style.
  function reelsPage() {
    var on = /^\/reels?\//.test(location.pathname);
    root.classList.toggle('lumen-reels', on);
    reelControls(on);
    if (!on && lastSheet) {
      lastSheet = false;
      root.classList.remove('lumen-sheet');
      post({ type: 'sheet', open: false });
    }
    if (!on) return;
    fitReels();
    // Instagram leaves a hidden text box focused over the video; let it go.
    var ae = document.activeElement;
    if (ae && ae !== document.body && !ae.closest('[role="dialog"]') &&
        (ae.tagName === 'TEXTAREA' || ae.tagName === 'INPUT' || ae.isContentEditable)) {
      ae.blur();
    }
  }

  // Stretch Instagram's reel list to the full screen, whatever its layout:
  // find the list holding the reel on screen, pin it to the screen, and grow
  // each reel frame that was sized to the old list height.
  var fitOld = 0;
  function fitReels() {
    var H = window.innerHeight;
    root.style.setProperty('--lumen-h', H + 'px');
    var vids = document.querySelectorAll('video'), best = null, area = 0;
    for (var i = 0; i < vids.length; i++) {
      var r = vids[i].getBoundingClientRect();
      var seen = Math.max(0, Math.min(r.bottom, H) - Math.max(r.top, 0)) * r.width;
      if (seen > area) { area = seen; best = vids[i]; }
      if (vids[i].videoWidth && vids[i].videoHeight / vids[i].videoWidth > 1.4) vids[i].classList.add('lumen-cover');
    }
    if (!best) return;
    var sc = scrollParent(best);
    var se = document.scrollingElement || root;
    if (!sc || sc === se || sc === document.body || sc === root) return;
    if (!sc.classList.contains('lumen-rs')) {
      fitOld = sc.clientHeight;
      if (!fitOld || Math.abs(fitOld - H) < 2) return;
      var idx = Math.round(sc.scrollTop / fitOld);
      sc.classList.add('lumen-rs');
      growReels(sc);
      sc.scrollTop = idx * H;
    } else {
      growReels(sc);
    }
  }
  function growReels(sc) {
    var vids = sc.querySelectorAll('video');
    for (var i = 0; i < vids.length; i++) {
      for (var n = vids[i].parentElement; n && n !== sc; n = n.parentElement) {
        if (!n.classList.contains('lumen-fit-h') && Math.abs(n.offsetHeight - fitOld) <= 2) n.classList.add('lumen-fit-h');
      }
    }
  }

  // Reel controls: auto-scroll and save buttons, hold to pause.
  var reelBar = null, hint = null, autoOn = false, pausedVid = null;
  try { autoOn = localStorage.getItem('lumen.auto') === '1'; } catch (e) {}
  var SVG = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">';
  var AUTO_SVG = SVG + '<path d="M7 5l5 5 5-5"/><path d="M7 13l5 5 5-5"/></svg>';
  var STORY_SVG = SVG + '<rect x="4" y="4" width="16" height="16" rx="5"/><path d="M12 8.5v7"/><path d="M8.5 12h7"/></svg>';
  var SAVE_SVG = SVG + '<path d="M12 4v11"/><path d="M7 10.5l5 5 5-5"/><path d="M5 20h14"/></svg>';
  var DONE_SVG = SVG + '<path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
  var PAUSE_SVG = '<svg viewBox="0 0 24 24" width="30" height="30" fill="currentColor"><rect x="6" y="5" width="4" height="14" rx="1"/><rect x="14" y="5" width="4" height="14" rx="1"/></svg>';
  var PAUSE_SMALL = '<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor"><rect x="6" y="5" width="4" height="14" rx="1"/><rect x="14" y="5" width="4" height="14" rx="1"/></svg>';
  var PLAY_SMALL = '<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor"><path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.5-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5z"/></svg>';
  function syncPauseIcon() {
    var pb = reelBar && reelBar.querySelector('[data-k="pause"]');
    var want = pausedVid ? 'play' : 'pause';
    if (pb && pb.getAttribute('data-s') !== want) {
      pb.setAttribute('data-s', want);
      pb.innerHTML = want === 'play' ? PLAY_SMALL : PAUSE_SMALL;
    }
  }
  function dialogOpen() {
    var ds = document.querySelectorAll('[role="dialog"]');
    for (var i = 0; i < ds.length; i++) {
      if (ds[i].getClientRects().length && !ds[i].closest('.lumen-hide')) return true;
    }
    return false;
  }
  function resumeReel() {
    var vid = mainVideo();
    if (!vid || vid === pausedVid || !vid.paused) return;
    var p = vid.play();
    if (p && p.catch) p.catch(function () {});
  }
  var PLAY_SVG = '<svg viewBox="0 0 24 24" width="30" height="30" fill="currentColor"><path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.5-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5z"/></svg>';
  function mainVideo() {
    var vids = document.querySelectorAll('video'), H = window.innerHeight, best = null, area = 0;
    for (var i = 0; i < vids.length; i++) {
      var r = vids[i].getBoundingClientRect();
      var seen = Math.max(0, Math.min(r.bottom, H) - Math.max(r.top, 0)) * Math.max(0, r.width);
      if (seen > area) { area = seen; best = vids[i]; }
    }
    return best;
  }
  function reelControls(on) {
    if (!on) { if (reelBar) reelBar.style.display = 'none'; return; }
    if (!document.body) return;
    if (!reelBar || !document.body.contains(reelBar)) {
      reelBar = document.createElement('div');
      reelBar.id = 'lumen-reelbar';
      reelBar.innerHTML = '<button data-k="auto" aria-label="Auto-scroll">' + AUTO_SVG + '</button>' +
        '<button data-k="save" aria-label="Save to Photos">' + SAVE_SVG + '</button>' +
        '<button data-k="pause" data-s="pause" aria-label="Pause">' + PAUSE_SMALL + '</button>' +
        '<button data-k="story" aria-label="Add to story">' + STORY_SVG + '</button>';
      reelBar.addEventListener('click', function (e) {
        e.preventDefault();
        e.stopPropagation();
        var b = e.target.closest ? e.target.closest('button') : null;
        if (!b) return;
        post({ type: 'tap' });
        var k = b.getAttribute('data-k');
        if (k === 'auto') setAuto(!autoOn);
        else if (k === 'pause') togglePause();
        else if (k === 'story') reelToStory();
        else saveReel(b);
      }, true);
      document.body.appendChild(reelBar);
    }
    reelBar.style.display = '';
    reelBar.classList.toggle('auto-on', autoOn);
  }
  function setAuto(on) {
    autoOn = on;
    try { localStorage.setItem('lumen.auto', on ? '1' : '0'); } catch (e) {}
    if (reelBar) reelBar.classList.toggle('auto-on', on);
    window.__lumenToast(on ? 'Auto-scroll on' : 'Auto-scroll off');
  }
  function saveReel(b) {
    var vid = mainVideo();
    if (!vid) { window.__lumenToast('No reel on screen'); return; }
    if (!saveMedia(reelScope(vid), vid)) return;
    b.innerHTML = DONE_SVG;
    setTimeout(function () { b.innerHTML = SAVE_SVG; }, 1400);
  }
  function flashState(paused) {
    if (!document.body) return;
    if (!hint || !document.body.contains(hint)) {
      hint = document.createElement('div');
      hint.id = 'lumen-pausehint';
      document.body.appendChild(hint);
    }
    hint.innerHTML = paused ? PAUSE_SVG : PLAY_SVG;
    hint.classList.remove('on');
    void hint.offsetWidth;
    hint.classList.add('on');
  }
  function togglePause() {
    var vid = mainVideo();
    if (!vid) return;
    if (pausedVid === vid) {
      pausedVid = null;
      var p = vid.play();
      if (p && p.catch) p.catch(function () {});
      flashState(false);
    } else {
      pausedVid = vid;
      vid.pause();
      flashState(true);
    }
    syncPauseIcon();
  }
  // Keep a paused reel paused even if Instagram tries to start it again.
  document.addEventListener('play', function (e) {
    if (!pausedVid || e.target !== pausedVid) return;
    if (mainVideo() === pausedVid) pausedVid.pause(); else pausedVid = null;
  }, true);
  // Auto-scroll: when the reel on screen reaches its end, move to the next.
  var autoVid = null, autoT = 0, autoAt = 0, stallAt = 0, lastSheet = false;
  setInterval(function () {
    if (!active || !root.classList.contains('lumen-reels')) return;
    var vid = mainVideo();
    if (pausedVid && vid !== pausedVid) pausedVid = null;
    syncPauseIcon();
    // Tell the app whether a comment or share sheet is open, so its tab swipe
    // can decide instantly without asking this busy page.
    var sheetNow = dialogOpen();
    if (sheetNow !== lastSheet) {
      lastSheet = sheetNow;
      root.classList.toggle('lumen-sheet', sheetNow);
      post({ type: 'sheet', open: sheetNow });
    }
    // Reels play on their own: restart one Instagram left paused (unless you
    // paused it, or a comment or share sheet is open).
    if (vid && vid.paused && vid !== pausedVid && document.visibilityState === 'visible' && !dialogOpen()) {
      if (!stallAt) stallAt = Date.now();
      else if (Date.now() - stallAt > 350) { stallAt = 0; resumeReel(); }
    } else {
      stallAt = 0;
    }
    if (!autoOn || !vid || vid.paused || Date.now() - autoAt < 1500) return;
    if (vid !== autoVid) { autoVid = vid; autoT = vid.currentTime; return; }
    var t = vid.currentTime, d = vid.duration;
    var atEnd = vid.ended || (d && isFinite(d) && d > 1 && t >= d - 0.35) || t + 0.5 < autoT;
    autoT = t;
    if (!atEnd) return;
    autoAt = Date.now();
    autoVid = null;
    var sc = document.querySelector('.lumen-rs') || scrollParent(vid);
    sc.scrollBy({ top: sc.clientHeight || window.innerHeight, behavior: 'smooth' });
  }, 250);

  // Close the open share or comment sheet (Lumen's edge-swipe way out).
  window.__lumenCloseSheet = function () {
    var ds = document.querySelectorAll('[role="dialog"]');
    for (var i = ds.length - 1; i >= 0; i--) {
      if (!ds[i].getClientRects().length) continue;
      var c = ds[i].querySelector('[aria-label="Close"]');
      if (c) {
        var btn = c.closest('[role="button"], button') || c;
        if (btn.click) btn.click(); else btn.dispatchEvent(new MouseEvent('click', { bubbles: true }));
        return true;
      }
    }
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', keyCode: 27, bubbles: true }));
    return false;
  };

  // Lumen's tab swipe: only when the swipe isn't meant for Instagram
  // (photo carousels, sideways lists, open sheets, typing, chats, stories).
  window.__lumenCanSwipe = function (x, y) {
    var p = location.pathname;
    if (creatingNow || p.indexOf('/direct/t/') === 0 || p.indexOf('/stories/') === 0) return false;
    var ae = document.activeElement;
    if (ae && (ae.tagName === 'INPUT' || ae.tagName === 'TEXTAREA' || ae.isContentEditable)) return false;
    for (var n = document.elementFromPoint(x, y), d = 0; n && n !== document.body && d < 25; n = n.parentElement, d++) {
      if (n.id === 'lumen-reelbar') return false;
      // A sheet under your finger (comments, share) keeps the swipe.
      if (n.getAttribute && n.getAttribute('role') === 'dialog') return false;
      if (n.tagName === 'ARTICLE' && n.querySelector('[aria-label="Next"], [aria-label="Go back"]')) return false;
      var cs = getComputedStyle(n);
      if (/(auto|scroll)/.test(cs.overflowX) && n.scrollWidth > n.clientWidth + 24 && n.clientWidth > 120) return false;
    }
    return true;
  };

  // ---------------------------------------------------------------
  // Creating: Instagram's story and post screens (and stories) get the
  // page to themselves. Lumen's styling, gestures and bar step aside.
  // ---------------------------------------------------------------
  var creatingNow = false, coreStyle = null;
  function isCreating() {
    var p = location.pathname;
    if (p.indexOf('/create') === 0 || p.indexOf('/stories/') === 0) return true;
    // Some editors open as a full-screen sheet without changing the address.
    var c = document.querySelector('[role="dialog"] canvas');
    if (!c) return false;
    var r = c.getBoundingClientRect();
    return r.width * r.height > window.innerWidth * window.innerHeight * 0.35;
  }
  function creatorMode() {
    var on = isCreating();
    var s = document.getElementById('lumen-style');
    var media = on ? 'not all' : 'all';
    if (s && s.media !== media) s.media = media;
    if (!coreStyle && document.head) {
      coreStyle = document.createElement('style');
      coreStyle.id = 'lumen-core';
      coreStyle.textContent = '.lumen-hide, html.lumen-create #lumen-reelbar, html.lumen-create #lumen-pausehint { display: none !important; }' +
        ' html.lumen-create #lumen-toast { position: fixed; left: 50%; bottom: 100px; transform: translateX(-50%); z-index: 2147483647;' +
        ' pointer-events: none; opacity: 0; background: rgba(20, 19, 28, 0.92); color: #fff; padding: 10px 16px; border-radius: 999px;' +
        ' font: 600 14px -apple-system, sans-serif; white-space: nowrap; } html.lumen-create #lumen-toast.on { opacity: 1; }';
      document.head.appendChild(coreStyle);
    }
    if (on === creatingNow) return;
    creatingNow = on;
    root.classList.toggle('lumen-create', on);
    if (active) post({ type: 'creating', on: on });
  }

  // ---------------------------------------------------------------
  // Stories: Lumen's composer feeds Instagram's own story upload. Tapping
  // Instagram's story button opens the composer instead of the bare picker.
  // ---------------------------------------------------------------
  var OWN = '.lumen-tostory, .lumen-savepost, #lumen-reelbar';
  var FRESH = 300000;
  var lastTapText = '', lastTapAt = 0;
  var storyInput = null, storyFile = null, storyAt = 0;
  var postInput = null, postFiles = null, postAt = 0;
  // While Lumen opens Instagram's "+" menu itself, no file picker may open.
  var menuUntil = 0;
  document.addEventListener('click', function (e) {
    var el = e.target && e.target.closest ? e.target.closest('a, button, [role="button"], [role="menuitem"], [aria-label]') : null;
    if (!el || el.closest(OWN)) return;
    lastTapText = (el.getAttribute('aria-label') || '') + ' ' + label(el).slice(0, 60);
    lastTapAt = Date.now();
  }, true);
  function feedInput(input, file) {
    try {
      var dt = new DataTransfer();
      var list = Array.isArray(file) ? file : [file];
      if (!input.multiple) list = list.slice(0, 1);
      for (var i = 0; i < list.length; i++) dt.items.add(list[i]);
      input.files = dt.files;
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
    } catch (e) {
      window.__lumenToast('Instagram didn\u2019t take it');
    }
  }
  function feedStory(input) {
    var file = storyFile;
    storyFile = null;
    if (/^video/.test(file.type) && !/video|\*\/\*|^$/.test(input.accept || '')) {
      post({ type: 'videoRefused' });
      return;
    }
    feedInput(input, file);
  }
  // An input Instagram keeps in the page is dead once it leaves the page;
  // one it never added to the page still works.
  function usable(held) {
    return held && (!held.inPage || document.contains(held.el));
  }
  var nativeClick = HTMLInputElement.prototype.click;
  HTMLInputElement.prototype.click = function () {
    if (this.type === 'file' && !quiet && /image|video|\*|^$/.test(this.accept || '') &&
        location.pathname.indexOf('/direct') !== 0) {
      var now = Date.now();
      if (now < menuUntil) {
        if (postFiles) {
          var many = postFiles;
          postFiles = null;
          menuUntil = 0;
          feedInput(this, many);
        }
        return;
      }
      var recent = now - lastTapAt < 3000;
      var held = { el: this, inPage: document.contains(this) };
      if (recent && /story/i.test(lastTapText)) {
        if (storyFile && now - storyAt < FRESH) { feedStory(this); return; }
        storyInput = held;
        post({ type: 'storyPick' });
        return;
      }
      if (recent && /new post|create post|^\s*(post|create)\s*$/i.test(lastTapText.trim())) {
        if (postFiles && now - postAt < FRESH) {
          var batch = postFiles;
          postFiles = null;
          feedInput(this, batch);
          return;
        }
        postInput = held;
        post({ type: 'postPick' });
        return;
      }
    }
    return nativeClick.apply(this, arguments);
  };
  // "Instagram's own uploader": the picker you'd get without Lumen.
  window.__lumenNativePick = function (kind) {
    var held = kind === 'story' ? storyInput : postInput;
    storyInput = null;
    postInput = null;
    if (!usable(held)) return false;
    nativeClick.call(held.el);
    return true;
  };

  // ---------------------------------------------------------------
  // Hand-off: walk Instagram's own buttons to its upload for you. If none
  // of them turns up, the app asks you to tap it yourself.
  // ---------------------------------------------------------------
  var CLICKABLE = 'a, button, [role="button"], [role="menuitem"], [role="link"]';
  function shown(el) {
    if (el.closest(OWN)) return false;
    var r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }
  function findBy(selector, re) {
    var els = document.querySelectorAll(selector);
    for (var i = 0; i < els.length; i++) {
      if (!shown(els[i])) continue;
      var a = (els[i].getAttribute('aria-label') || '').trim();
      var t = (els[i].textContent || '').trim();
      if (re.test(a) || (t.length < 60 && re.test(t))) return els[i];
    }
    return null;
  }
  function press(el, name) {
    var hit = el.closest(CLICKABLE) || el;
    if (hit.click) hit.click(); else hit.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
    lastTapText = name;
    lastTapAt = Date.now();
  }
  function pressAs(el, name) {
    // The name must be known while the click runs: Instagram opens its file
    // picker inside it.
    var hit = el.closest(CLICKABLE) || el;
    var tag = function () { lastTapText = name; lastTapAt = Date.now(); };
    hit.addEventListener('click', tag, { capture: true, once: true });
    press(el, name);
    hit.removeEventListener('click', tag, true);
  }
  var walkID = 0;
  function handOff(kind) {
    var id = ++walkID, start = Date.now(), wentHome = false, menu = 0, tile = false;
    var story = kind === 'story';
    function waiting() { return story ? !!storyFile : !!postFiles; }
    function step() {
      if (id !== walkID || !waiting()) { menuUntil = 0; return; }
      if (Date.now() - start > 12000) { giveUp(); return; }
      var direct = story ? findBy('[aria-label], ' + CLICKABLE, /^(add to (your )?story|new story|create story|add story)$/i) : null;
      if (direct) { pressAs(direct, 'story'); setTimeout(step, 1500); return; }
      if (location.pathname !== '/') {
        if (wentHome) { setTimeout(step, 300); return; }
        wentHome = true;
        var home = document.querySelector('a[href="/"]');
        if (!home) { giveUp(); return; }
        home.click();
        setTimeout(step, 900);
        return;
      }
      if (menu === 0) {
        menu = 1;
        var plus = findBy('svg[aria-label], [aria-label]', /^(new post|create|new)$/i);
        if (plus) {
          menuUntil = Date.now() + 1200;
          pressAs(plus, 'menu');
          setTimeout(step, 700);
          return;
        }
      }
      if (menu === 1) {
        menu = 2;
        menuUntil = 0;
        var item = findBy('[role="menuitem"], [role="dialog"] *, [role="menu"] *, ' + CLICKABLE, story ? /^story$/i : /^post$/i);
        if (item) { pressAs(item, story ? 'story' : 'post'); setTimeout(step, 1500); return; }
        document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', keyCode: 27, bubbles: true }));
      }
      if (story && !tile) {
        tile = true;
        var mine = findBy(CLICKABLE, /^your story$/i);
        if (mine) {
          pressAs(mine, 'story');
          setTimeout(function () {
            // You already have a story up: that opened it. Step back out.
            if (storyFile && location.pathname.indexOf('/stories/') === 0) history.back();
            setTimeout(step, 700);
          }, 1300);
          return;
        }
      }
      giveUp();
    }
    function giveUp() {
      menuUntil = 0;
      post({ type: 'needTap', kind: kind });
    }
    step();
    return 'started';
  }
  function toBytes(b64) {
    var bin = atob(b64), bytes = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return bytes;
  }
  function takeStory(file) {
    var held = storyInput;
    storyInput = null;
    storyFile = file;
    storyAt = Date.now();
    if (usable(held)) { feedStory(held.el); return 'fed'; }
    return handOff('story');
  }
  window.__lumenStoryFile = function (b64) {
    return takeStory(new File([toBytes(b64)], 'story.jpg', { type: 'image/jpeg', lastModified: Date.now() }));
  };
  // Videos arrive in pieces.
  var pieces = [];
  window.__lumenStoryVideo = function (b64, first, last) {
    if (first) pieces = [];
    pieces.push(toBytes(b64));
    if (!last) return 'more';
    var file = new File(pieces, 'story.mp4', { type: 'video/mp4', lastModified: Date.now() });
    pieces = [];
    return takeStory(file);
  };
  window.__lumenPostFiles = function (list) {
    var files = [];
    for (var i = 0; i < list.length; i++) {
      files.push(new File([toBytes(list[i])], 'post-' + (i + 1) + '.jpg', { type: 'image/jpeg', lastModified: Date.now() }));
    }
    var held = postInput;
    postInput = null;
    if (usable(held)) { feedInput(held.el, files); return 'fed'; }
    postFiles = files;
    postAt = Date.now();
    return handOff('post');
  };

  // ---------------------------------------------------------------
  // What's in each post: Instagram sends every post's full-size pictures and
  // videos along with the page. Lumen keeps their addresses (in memory only)
  // so Save and Add to story get the real files, videos included.
  // ---------------------------------------------------------------
  var media = {}, mediaOrder = [], byFile = {};
  function fileOf(u) {
    try { return new URL(u, location.origin).pathname.split('/').pop(); } catch (e) { return ''; }
  }
  function largest(list) {
    var best = null;
    for (var i = 0; list && i < list.length; i++) {
      if (!list[i] || !(list[i].url || list[i].src)) continue;
      if (!best || (list[i].width || list[i].config_width || 0) > (best.width || best.config_width || 0)) best = list[i];
    }
    return best ? (best.url || best.src) : '';
  }
  function remember(o, code) {
    var kids = o.carousel_media;
    if ((!kids || !kids.length) && o.edge_sidecar_to_children && o.edge_sidecar_to_children.edges) {
      kids = o.edge_sidecar_to_children.edges.map(function (e) { return e && e.node; });
    }
    var items = [], files = [];
    (kids && kids.length ? kids : [o]).forEach(function (m) {
      if (!m) return;
      var cands = (m.image_versions2 && m.image_versions2.candidates) || m.display_resources || [];
      var it = { image: largest(cands) || m.display_url || '', video: largest(m.video_versions) || m.video_url || '' };
      if (!it.image && !it.video) return;
      var n = items.push(it) - 1;
      cands.concat(m.video_versions || [], [{ url: it.image }, { url: it.video }]).forEach(function (c) {
        var f = c && (c.url || c.src) && fileOf(c.url || c.src);
        if (f) files.push([f, n]);
      });
    });
    if (!items.length) return;
    var old = media[code];
    var hasVideo = function (l) { return l.some(function (x) { return x.video; }); };
    if (old && (old.items.length > items.length || (hasVideo(old.items) && !hasVideo(items)))) return;
    var user = o.user || o.owner || {};
    var cap = o.caption && typeof o.caption === 'object' ? o.caption.text : o.caption;
    if (!cap && o.edge_media_to_caption && o.edge_media_to_caption.edges && o.edge_media_to_caption.edges[0]) {
      cap = o.edge_media_to_caption.edges[0].node.text;
    }
    if (!old) mediaOrder.push(code);
    media[code] = { code: code, items: items, files: files, user: user.username || (old && old.user) || '',
      avatar: user.profile_pic_url || (old && old.avatar) || '', caption: typeof cap === 'string' ? cap : '' };
    files.forEach(function (f) { byFile[f[0]] = { code: code, index: f[1] }; });
    if (mediaOrder.length > 500) {
      var gone = media[mediaOrder.shift()];
      if (gone) {
        delete media[gone.code];
        gone.files.forEach(function (f) { if (byFile[f[0]] && byFile[f[0]].code === gone.code) delete byFile[f[0]]; });
      }
    }
  }
  function walk(top) {
    var stack = [top], left = 200000;
    while (stack.length && left-- > 0) {
      var o = stack.pop();
      if (!o || typeof o !== 'object') continue;
      var code = o.code || o.shortcode;
      if (typeof code === 'string' && (o.image_versions2 || o.video_versions || o.carousel_media || o.display_url)) remember(o, code);
      for (var k in o) { if (o[k] && typeof o[k] === 'object') stack.push(o[k]); }
    }
  }
  var HAS_MEDIA = /"(image_versions2|video_versions|display_url|carousel_media)"/;
  function learn(text) {
    if (typeof text !== 'string' || !HAS_MEDIA.test(text)) return;
    text = text.replace(/^for\s*\(;;\);/, '');
    try { walk(JSON.parse(text)); return; } catch (e) {}
    text.split('\n').forEach(function (line) {
      if (!HAS_MEDIA.test(line)) return;
      try { walk(JSON.parse(line)); } catch (e) {}
    });
  }
  var readScripts = new WeakSet();
  function learnFromPage() {
    var list = document.querySelectorAll('script[type="application/json"]');
    for (var i = 0; i < list.length; i++) {
      if (readScripts.has(list[i])) continue;
      readScripts.add(list[i]);
      learn(list[i].textContent);
    }
  }
  var DATA_URL = /\/graphql|\/api\/v1\//;

  // ---------------------------------------------------------------
  // Posts and reels you find: save them to Photos, or put them on your story.
  // ---------------------------------------------------------------
  // Only sideways counts: the slides of a carousel sit side by side, and the
  // post may be partly scrolled off the top when you tap its buttons.
  function visibleArea(r) {
    return Math.max(0, Math.min(r.right, window.innerWidth) - Math.max(r.left, 0)) * r.height;
  }
  // The picture or video showing in a post (the current slide of a carousel).
  function onScreen(scope, vid) {
    var img = null, area = 0, i, a;
    var imgs = scope.querySelectorAll('img');
    for (i = 0; i < imgs.length; i++) {
      if (/profile picture/i.test(imgs[i].alt || '')) continue;
      var r = imgs[i].getBoundingClientRect();
      a = visibleArea(r);
      if (a > area && r.width > 120) { area = a; img = imgs[i]; }
    }
    if (!vid) {
      var vids = scope.querySelectorAll('video');
      for (i = 0; i < vids.length; i++) {
        a = visibleArea(vids[i].getBoundingClientRect());
        if (a > 0 && a >= area * 0.8) { area = a; vid = vids[i]; }
      }
    }
    return { img: img, vid: vid };
  }
  var CODE = /\/(?:p|reels?|tv)\/([A-Za-z0-9_-]{5,})/;
  function lookup(scope, seen) {
    learnFromPage();
    var names = [];
    if (seen.vid) names.push(seen.vid.poster, seen.vid.currentSrc || seen.vid.src);
    if (seen.img) names.push(seen.img.currentSrc || seen.img.src);
    for (var i = 0; i < names.length; i++) {
      var hit = names[i] && byFile[fileOf(names[i])];
      if (hit && media[hit.code]) return { rec: media[hit.code], index: hit.index };
    }
    var links = scope.querySelectorAll('a[href]'), code = null;
    for (var j = 0; j < links.length && !code; j++) {
      var m = links[j].getAttribute('href').match(CODE);
      if (m && media[m[1]]) code = m[1];
    }
    if (!code) {
      var here = location.pathname.match(CODE);
      if (here && media[here[1]]) code = here[1];
    }
    if (!code) return null;
    var rec = media[code], index = 0;
    // A video slide with no name to go by: it's the post's video.
    if (seen.vid) for (var k = 0; k < rec.items.length; k++) { if (rec.items[k].video) { index = k; break; } }
    return { rec: rec, index: index };
  }
  function saveMedia(scope, vid) {
    var seen = onScreen(scope, vid), found = lookup(scope, seen), items = [], index = 0;
    if (found) {
      items = found.rec.items.map(function (it) {
        return it.video ? { kind: 'video', url: it.video } : { kind: 'image', url: it.image };
      });
      index = found.index;
      if (seen.vid && items[index].kind !== 'video') items = [];
    }
    if (!items.length && seen.vid) {
      var src = seen.vid.currentSrc || seen.vid.src || '';
      if (/^https?:/.test(src)) items = [{ kind: 'video', url: src }];
    } else if (!items.length && seen.img) {
      items = [{ kind: 'image', url: bestFromSrcset(seen.img) }];
    }
    if (!items.length) {
      window.__lumenToast(seen.vid ? 'Open the post first, then save' : 'Nothing to save here');
      return false;
    }
    if (index >= items.length) index = 0;
    post({ type: 'save', items: items, index: index });
    return true;
  }
  function cardData(scope, vid) {
    var seen = onScreen(scope, vid), found = lookup(scope, seen);
    var d = { type: 'toStory' };
    vid = seen.vid;
    var shownEl = vid || seen.img;
    if (vid) {
      d.isVideo = true;
      d.poster = vid.poster || '';
      var src = vid.currentSrc || vid.src || '';
      if (/^https?:/.test(src)) d.video = src;
    } else if (seen.img) {
      d.image = bestFromSrcset(seen.img);
    }
    if (shownEl) {
      var r = shownEl.getBoundingClientRect();
      d.rect = { x: Math.max(0, r.left), y: Math.max(0, r.top),
        w: Math.min(r.right, window.innerWidth) - Math.max(0, r.left),
        h: Math.min(r.bottom, window.innerHeight) - Math.max(0, r.top) };
    }
    var links = scope.querySelectorAll('a[href^="/"]');
    for (var k = 0; k < links.length; k++) {
      var t = (links[k].textContent || '').trim();
      if (/^[A-Za-z0-9._]{2,30}$/.test(t) && links[k].getAttribute('href') === '/' + t + '/') { d.handle = t; break; }
    }
    var av = scope.querySelector('img[alt*="profile picture" i]');
    if (av) d.avatar = av.currentSrc || av.src;
    var h1 = scope.querySelector('h1');
    var caption = h1 ? h1.textContent : '';
    if (!caption) {
      var spans = scope.querySelectorAll('span[dir="auto"], div[dir="auto"]');
      for (var s = 0; s < spans.length; s++) {
        var txt = (spans[s].textContent || '').trim();
        if (txt.length > caption.length && txt.length < 500 && txt !== d.handle &&
            !/^(\d[\d,.kKmM]*\s+)?(likes?|comments?|views?)$/i.test(txt) && !/^View all/i.test(txt)) caption = txt;
      }
    }
    if (found) {
      var it = found.rec.items[found.index];
      if (it.image) d.image = it.image;
      if (it.video) { d.isVideo = true; d.video = it.video; }
      if (found.rec.user) d.handle = found.rec.user;
      if (found.rec.avatar) d.avatar = found.rec.avatar;
      if (found.rec.caption) caption = found.rec.caption;
    }
    d.caption = (caption || '').replace(/\s+/g, ' ').trim().slice(0, 300);
    var link = scope.querySelector('a[href*="/p/"], a[href*="/reel/"]');
    d.url = found ? location.origin + '/p/' + found.rec.code + '/'
      : (link ? new URL(link.getAttribute('href'), location.origin).href : location.href);
    return d;
  }
  function reelScope(vid) {
    var scope = vid.parentElement;
    for (var i = 0; i < 12 && scope && scope !== document.body; i++) {
      var named = scope.querySelector('a[href^="/"]');
      if (named && scope.getBoundingClientRect().height >= window.innerHeight * 0.6 &&
          /^[A-Za-z0-9._]{2,30}$/.test((named.textContent || '').trim())) break;
      scope = scope.parentElement;
    }
    return scope || document.body;
  }
  function reelToStory() {
    var vid = mainVideo();
    if (!vid) { window.__lumenToast('No reel on screen'); return; }
    post(cardData(reelScope(vid), vid));
  }
  // The post around a button: its article, or on a post's own page the
  // smallest box that also holds the picture or video.
  function postScope(btn) {
    var art = btn.closest('article');
    if (art) return art;
    for (var n = btn.parentElement, d = 0; n && n !== document.body && d < 16; n = n.parentElement, d++) {
      var seen = onScreen(n, null);
      if (seen.img || seen.vid || n.querySelector('video')) return n;
    }
    return null;
  }
  function postButton(cls, name, svg, run) {
    var b = document.createElement('div');
    b.className = cls;
    b.setAttribute('role', 'button');
    b.setAttribute('aria-label', name);
    b.innerHTML = svg.replace('width="20" height="20"', 'width="24" height="24"');
    b.addEventListener('click', function (e) {
      e.preventDefault();
      e.stopPropagation();
      var scope = postScope(e.currentTarget);
      post({ type: 'tap' });
      if (scope) run(scope);
    }, true);
    return b;
  }
  function addPostButtons() {
    if (/^\/(reels?|direct|stories|create|accounts)\b/.test(location.pathname)) return;
    var shares = document.querySelectorAll('main svg[aria-label="Share"], main svg[aria-label="Share Post"], ' +
      'article svg[aria-label="Share"], article svg[aria-label="Share Post"], article svg[aria-label="Send"]');
    for (var i = 0; i < shares.length; i++) {
      var btn = shares[i].closest('button, [role="button"]');
      if (!btn || !btn.parentElement || btn.parentElement.querySelector('.lumen-tostory') || !postScope(btn)) continue;
      var story = postButton('lumen-tostory', 'Add to story', STORY_SVG, function (scope) { post(cardData(scope, null)); });
      var save = postButton('lumen-savepost', 'Save to Photos', SAVE_SVG, function (scope) { saveMedia(scope, null); });
      btn.insertAdjacentElement('afterend', story);
      story.insertAdjacentElement('afterend', save);
    }
  }

  // ---------------------------------------------------------------
  // Uploads: when Instagram confirms a story or post, tell Lumen, and if its
  // "uploading" screen is still up afterwards, Lumen goes back to your feed.
  // ---------------------------------------------------------------
  var uploadSent = 0, uploadDone = 0;
  function stuckUpload() {
    if (location.pathname.indexOf('/create') === 0) return true;
    var els = document.querySelectorAll('div, span, p');
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (el.children.length > 1) continue;
      var t = (el.textContent || '').trim();
      if (t.length < 40 && /^(uploading|posting|sharing)(\s+(to\s+)?(your\s+)?(story|post|photo|reel|video))?\s*(\u2026|\.{2,3})?$/i.test(t) &&
          el.getClientRects().length) return true;
    }
    return false;
  }
  function uploaded(url, status) {
    if (status < 200 || status >= 300 || location.pathname.indexOf('/direct') === 0) return;
    if (/rupload_ig/.test(url)) {
      var sent = uploadSent = Date.now();
      // Safety net: it went up but Instagram never said it finished.
      setTimeout(function () {
        if (uploadSent !== sent || uploadDone >= sent || !stuckUpload()) return;
        // Still choosing or captioning on Instagram's own editor: leave it be.
        if (location.pathname.indexOf('/create') === 0 && !/uploading|posting|sharing/i.test(document.body.innerText || '')) return;
        uploadDone = Date.now();
        post({ type: 'uploaded', kind: 'story', stuck: true });
      }, 20000);
      return;
    }
    if (!/configure/.test(url)) return;
    uploadDone = Date.now();
    var kind = /story/.test(url) ? 'story' : 'post';
    setTimeout(function () { post({ type: 'uploaded', kind: kind, stuck: stuckUpload() }); }, 2500);
  }
  (function () {
    var X = XMLHttpRequest.prototype, open = X.open, send = X.send;
    X.open = function (method, url) {
      this.__lumenUrl = String(url || '');
      return open.apply(this, arguments);
    };
    X.send = function () {
      var xhr = this, url = xhr.__lumenUrl || '';
      if (/configure|rupload_ig/.test(url)) {
        xhr.addEventListener('loadend', function () { uploaded(url, xhr.status); });
      } else if (DATA_URL.test(url)) {
        xhr.addEventListener('load', function () {
          var kind = xhr.responseType;
          if (kind !== '' && kind !== 'text' && kind !== 'json') return;
          var body = kind === 'json' ? xhr.response : xhr.responseText;
          setTimeout(function () { if (kind === 'json') walk(body); else learn(body); }, 60);
        });
      }
      return send.apply(this, arguments);
    };
    var nativeFetch = window.fetch;
    if (nativeFetch) {
      window.fetch = function (input) {
        var url = typeof input === 'string' ? input : ((input && (input.url || input.href)) || '');
        var p = nativeFetch.apply(this, arguments);
        if (/configure|rupload_ig/.test(url)) {
          p.then(function (r) { uploaded(url, r.status); }, function () {});
        } else if (DATA_URL.test(url)) {
          p.then(function (r) {
            r.clone().text().then(function (t) { setTimeout(function () { learn(t); }, 60); }, function () {});
          }, function () {});
        }
        return p;
      };
    }
  })();

  // Instagram's top bar becomes frosted glass.
  function markTopbar() {
    var icons = document.querySelectorAll('svg[aria-label="Instagram"], svg[aria-label="Notifications"], ' +
      'svg[aria-label="New post"], svg[aria-label="Back"]');
    for (var i = 0; i < icons.length; i++) {
      if (icons[i].closest('.lumen-topbar')) continue;
      var box = fixedAncestor(icons[i]);
      if (!box || box.classList.contains('lumen-topbar') || box.classList.contains('lumen-igbar')) continue;
      var r = box.getBoundingClientRect();
      if (r.top <= 2 && r.height < 90 && r.width > window.innerWidth * 0.8) box.classList.add('lumen-topbar');
    }
  }

  // The menu bar slides away while you scroll down and returns when you
  // scroll up (not on reels or inside a chat).
  var lastY = 0, barDown = false, scrollEl = null;
  function showBar() {
    if (barDown) { barDown = false; post({ type: 'scroll', down: false }); }
  }
  document.addEventListener('scroll', function (e) {
    if (!active || quiet || feeder || creatingNow) return;
    var p = location.pathname;
    if (p.indexOf('/reel') === 0 || p.indexOf('/direct/t/') === 0) { showBar(); return; }
    var t = (e.target === document || e.target === document.body) ? (document.scrollingElement || root) : e.target;
    if (!t || t.nodeType !== 1 || t.scrollHeight - t.clientHeight < 200) return;
    if (scrollEl !== t) { scrollEl = t; lastY = t.scrollTop; return; }
    var y = t.scrollTop, dy = y - lastY;
    if (y < 60) { lastY = y; showBar(); return; }
    if (Math.abs(dy) < 14) return;
    lastY = y;
    var down = dy > 0;
    if (down !== barDown) { barDown = down; post({ type: 'scroll', down: down }); }
  }, { passive: true, capture: true });

  // Each new page fades in softly.
  function pageEnter() {
    showBar();
    lastHeavy = 0;
    scrollEl = null;
    if (creatingNow) return;
    if (quiet || feeder || location.pathname.indexOf('/reel') === 0) return;
    setTimeout(function () {
      var m = document.querySelector('main') || document.body;
      if (!m) return;
      m.classList.remove('lumen-enter');
      void m.offsetWidth;
      m.classList.add('lumen-enter');
    }, 40);
  }

  // ---------------------------------------------------------------
  // Instagram's own bottom bar stays in the page (invisible) so its
  // links still work; the native tab bar replaces it.
  // ---------------------------------------------------------------
  var tabbar = null, lastChrome = '', username = null, avatar = null;
  var KNOWN = { '/': 1, '/explore/': 1, '/reels/': 1, '/direct/inbox/': 1 };

  function findTabbar() {
    if (tabbar && document.contains(tabbar)) return tabbar;
    tabbar = null;
    var cands = document.querySelectorAll('a[href="/"], a[href="/explore/"], a[href="/reels/"], a[href="/direct/inbox/"]');
    for (var i = 0; i < cands.length; i++) {
      var box = fixedAncestor(cands[i]);
      if (!box) continue;
      var r = box.getBoundingClientRect();
      if (r.height > 0 && r.height < 140 && r.bottom >= window.innerHeight - 4 && r.top > window.innerHeight / 2) {
        tabbar = box;
        break;
      }
    }
    if (tabbar) tabbar.classList.add('lumen-igbar');
    return tabbar;
  }

  function reportChrome(force) {
    if (!active && !force) return;
    var bar = findTabbar();
    if (bar) {
      var links = bar.querySelectorAll('a[href]');
      for (var i = 0; i < links.length; i++) {
        var h = links[i].getAttribute('href');
        if (!KNOWN[h] && /^\/[A-Za-z0-9._]+\/$/.test(h)) {
          username = h.slice(1, -1);
          var im = links[i].querySelector('img');
          if (im) avatar = im.currentSrc || im.src;
        }
      }
    }
    var dm = 0;
    var dmLink = document.querySelector('a[href="/direct/inbox/"]');
    if (dmLink) {
      var m = (dmLink.textContent || '').match(/\d+/) || (dmLink.getAttribute('aria-label') || '').match(/\d+/);
      if (m) dm = parseInt(m[0], 10);
    }
    var p = location.pathname;
    var onLogin = /^\/accounts\/(login|emailsignup|signup)/.test(p);
    var loggedIn = !onLogin && (/(^|;\s*)ds_user_id=/.test(document.cookie) || !!username || !!dmLink);
    var info = { type: 'chrome', path: p, username: username, avatar: avatar, dm: dm, dmFound: !!dmLink, loggedIn: loggedIn };
    var key = JSON.stringify(info);
    if (force || key !== lastChrome) { lastChrome = key; post(info); }
  }

  window.__lumenSetActive = function (on) {
    active = !!on;
    if (!active) {
      var vids = document.querySelectorAll('video');
      for (var i = 0; i < vids.length; i++) { try { vids[i].pause(); } catch (e) {} }
    } else {
      reportChrome(true);
      // The app brings its bar back on every tab switch; stay in step, or
      // the next scroll down wouldn't hide it.
      barDown = false;
      scrollEl = null;
      lastHeavy = 0;
      post({ type: 'creating', on: creatingNow });
      if (root.classList.contains('lumen-reels')) setTimeout(resumeReel, 60);
    }
  };

  // Tab root: tapping the open tab goes back to its top level, then scrolls up.
  window.__lumenGo = function (path) {
    if (location.pathname === path) {
      window.scrollTo({ top: 0, behavior: 'smooth' });
      return;
    }
    var sel = 'a[href="' + path + '"]';
    var a = (tabbar && tabbar.querySelector(sel)) || document.querySelector(sel);
    if (a) a.click(); else location.assign(path);
  };

  // ---------------------------------------------------------------
  // Back navigation: return to the same spot if the page lost it.
  // ---------------------------------------------------------------
  var SCROLL_KEY = '__lumen_scroll__';
  function positions() {
    try { return JSON.parse(sessionStorage.getItem(SCROLL_KEY) || '{}'); } catch (e) { return {}; }
  }
  function saveScroll() {
    try {
      var p = positions();
      p[location.pathname] = window.scrollY;
      sessionStorage.setItem(SCROLL_KEY, JSON.stringify(p));
    } catch (e) {}
  }
  function restoreIfLost(path) {
    var y = positions()[path];
    if (!y || y < 80) return;
    setTimeout(function () {
      if (location.pathname !== path || window.scrollY > 40) return;
      var tries = 0;
      (function attempt() {
        var se = document.scrollingElement || root;
        if (se.scrollHeight - window.innerHeight >= y - 5) { window.scrollTo(0, y); return; }
        if (++tries < 25) setTimeout(attempt, 100);
      })();
    }, 250);
  }
  var pushState = history.pushState;
  history.pushState = function () {
    saveScroll();
    var out = pushState.apply(this, arguments);
    if (active && !quiet) startProgress();
    requestAnimationFrame(function () { creatorMode(); routeCheck(false); pageEnter(); });
    return out;
  };
  window.addEventListener('popstate', function () {
    if (active && !quiet) startProgress();
    requestAnimationFrame(function () { creatorMode(); routeCheck(false); pageEnter(); });
    restoreIfLost(location.pathname);
  });

  // ---------------------------------------------------------------
  // Focus mode and route changes
  // ---------------------------------------------------------------
  var seenPosts = new WeakSet();
  function markSuggested() {
    if (!root.classList.contains('lumen-focus')) return;
    var posts = document.querySelectorAll('article');
    for (var i = 0; i < posts.length; i++) {
      var a = posts[i];
      if (seenPosts.has(a)) continue;
      var head = (a.textContent || '').slice(0, 400);
      if (head.length < 40) continue;
      seenPosts.add(a);
      if (/Suggested for you|Suggested posts|Sponsored/i.test(head)) a.classList.add('lumen-suggested');
    }
  }

  var lastPath = '';
  function routeCheck(force) {
    var p = location.pathname;
    if (p === lastPath && !force) return;
    lastPath = p;
    if (!quiet && root.classList.contains('lumen-focus') && (p === '/reels/' || p.indexOf('/explore') === 0)) {
      location.replace('/');
      return;
    }
    reportChrome(false);
  }

  // ---------------------------------------------------------------
  // Touch: long-press to save media or share a post, pinch to zoom,
  // swipe down to dismiss the keyboard in DMs.
  // ---------------------------------------------------------------
  var pressTimer = null, startX = 0, startY = 0, pressShare = null, kbY = null;
  var suppressUntil = 0, lastZoom = 0;
  function cancelPress() { clearTimeout(pressTimer); pressTimer = null; }

  function longPress() {
    pressTimer = null;
    if (pressShare) {
      var art = pressShare.closest('article');
      var link = art && art.querySelector('a[href*="/p/"], a[href*="/reel/"]');
      var url = link ? new URL(link.getAttribute('href'), location.origin).href : location.href;
      suppressUntil = Date.now() + 800;
      post({ type: 'share', url: url });
      return;
    }
  }

  document.addEventListener('touchstart', function (e) {
    // No pinch-zoom, long-press or keyboard tricks inside Instagram's editors.
    if (creatingNow) { cancelPress(); return; }
    if (e.touches.length === 2) {
      cancelPress();
      var mx = (e.touches[0].clientX + e.touches[1].clientX) / 2;
      var my = (e.touches[0].clientY + e.touches[1].clientY) / 2;
      var img = mediaAt(mx, my);
      if (img && img.tagName === 'IMG' && Date.now() - lastZoom > 800) {
        lastZoom = Date.now();
        post({ type: 'zoom', url: bestFromSrcset(img) });
      }
      return;
    }
    if (e.touches.length !== 1) { cancelPress(); return; }
    startX = e.touches[0].clientX;
    startY = e.touches[0].clientY;
    var target = e.target && e.target.closest ? e.target : null;
    pressShare = target ? target.closest('[aria-label^="Share"]') : null;
    var ae = document.activeElement;
    kbY = (location.pathname.indexOf('/direct/') === 0 && ae &&
           (ae.tagName === 'TEXTAREA' || ae.tagName === 'INPUT' || ae.isContentEditable) &&
           !(target && ae.contains(target))) ? startY : null;
    cancelPress();
    if (target && target.closest(OWN)) return;
    pressTimer = setTimeout(longPress, 550);
  }, { passive: true, capture: true });

  document.addEventListener('touchmove', function (e) {
    var t = e.touches[0];
    if (!t) return;
    if (kbY !== null && t.clientY - kbY > 40) {
      if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
      kbY = null;
    }
    if (pressTimer && (Math.abs(t.clientX - startX) > 10 || Math.abs(t.clientY - startY) > 10)) cancelPress();
  }, { passive: true, capture: true });
  document.addEventListener('touchend', cancelPress, { passive: true, capture: true });
  document.addEventListener('touchcancel', cancelPress, { passive: true, capture: true });

  // A long-press shouldn't also count as a tap on release.
  document.addEventListener('click', function (e) {
    if (Date.now() < suppressUntil) { e.preventDefault(); e.stopPropagation(); }
  }, true);

  // Haptics on real taps; remember scroll before following links.
  var lastTap = 0;
  document.addEventListener('click', function (e) {
    if (!e.isTrusted || !e.target || !e.target.closest) return;
    if (e.target.closest('a[href]')) saveScroll();
    var t = e.target.closest('button, [role="button"], a, [role="link"], [role="tab"]');
    if (!t) return;
    var now = Date.now();
    if (now - lastTap < 60) return;
    lastTap = now;
    post({ type: 'tap' });
  }, true);

  // ---------------------------------------------------------------
  // Keep everything applied as Instagram re-renders, without
  // re-checking the whole page more than about twice a second.
  // ---------------------------------------------------------------
  var pending = false;
  // Whole-page scans (pop-ups, suggested posts, the top bar) run at most
  // about once a second; the cheap checks run on every change.
  var lastHeavy = 0, trailing = null;
  function tick() {
    try {
      ensureStyle();
      if (feeder) return;
      fixViewport();
      creatorMode();
      if (!active) return;
      var heavy = Date.now() - lastHeavy > 1200;
      if (heavy) { lastHeavy = Date.now(); hideAppPrompts(); }
      else if (!trailing) {
        // The page may go quiet now: make sure the full scan still follows.
        trailing = setTimeout(function () { trailing = null; schedule(); }, 1250);
      }
      if (quiet) return;
      if (heavy) markSuggested();
      routeCheck(false);
      reportChrome(false);
      reelsPage();
      if (heavy && !creatingNow) markTopbar();
      if (heavy && !creatingNow) addPostButtons();
      if (heavy) learnFromPage();
    } catch (e) {}
  }
  function schedule() {
    if (pending) return;
    pending = true;
    setTimeout(function () { pending = false; tick(); }, 400);
  }
  new MutationObserver(function () {
    if (progRunning) {
      clearTimeout(progSettle);
      progSettle = setTimeout(finishProgress, 350);
    }
    schedule();
  }).observe(root, { childList: true, subtree: true });
  document.addEventListener('DOMContentLoaded', schedule);
  window.addEventListener('resize', schedule);
  schedule();
})();
