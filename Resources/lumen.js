// Lumen UI layer: theme, app-banner removal, focus mode, long-press save,
// haptics. Injected at document-start alongside shield.js.
(function () {
  'use strict';
  if (!/(^|\.)instagram\.com$/.test(location.hostname)) return;
  if (window.__lumenUI) return;
  window.__lumenUI = true;

  var root = document.documentElement;
  function post(msg) {
    try { window.webkit.messageHandlers.lumen.postMessage(msg); } catch (e) {}
  }

  // ---------------------------------------------------------------
  // Focus mode state, applied before first paint so nothing flashes.
  // ---------------------------------------------------------------
  var FOCUS_KEY = '__lumen_focus__';
  try { if (localStorage.getItem(FOCUS_KEY) === '1') root.classList.add('lumen-focus'); } catch (e) {}
  root.classList.add('lumen');

  // ---------------------------------------------------------------
  // Theme: pure black, violet accents, rounded system type, frosted
  // bottom bar. Instagram's colours are CSS variables (RGB triplets).
  // ---------------------------------------------------------------
  var CSS = [
    ':root, .__ig-dark-mode, .__ig-light-mode {',
    '  --ig-primary-background: 0, 0, 0 !important;',
    '  --ig-secondary-background: 14, 14, 18 !important;',
    '  --ig-elevated-background: 20, 19, 28 !important;',
    '  --ig-highlight-background: 28, 26, 40 !important;',
    '  --ig-banner-background: 14, 14, 18 !important;',
    '  --ig-primary-button: 124, 107, 255 !important;',
    '  --ig-primary-button-hover: 104, 88, 235 !important;',
    '  --ig-link: 167, 155, 255 !important;',
    '  --ig-focus-stroke: 124, 107, 255 !important;',
    '  --ig-separator: 36, 34, 50 !important;',
    '  --ig-elevated-separator: 36, 34, 50 !important;',
    '}',
    'html, body { background: #000 !important; -webkit-tap-highlight-color: transparent; }',
    'body, body *:not(svg):not(path) { font-family: ui-rounded, -apple-system, system-ui, sans-serif !important; }',
    'img, video { -webkit-touch-callout: none; -webkit-user-select: none; user-select: none; }',
    '::-webkit-scrollbar { display: none; }',
    '.lumen-hide { display: none !important; }',

    '.lumen-tabbar {',
    '  background: rgba(8, 8, 12, 0.72) !important;',
    '  -webkit-backdrop-filter: saturate(160%) blur(22px) !important;',
    '  backdrop-filter: saturate(160%) blur(22px) !important;',
    '  border-top: 0.5px solid rgba(124, 107, 255, 0.28) !important;',
    '}',
    '.lumen-tabbar a, .lumen-tabbar a svg { transition: color .2s ease, filter .2s ease; }',
    '.lumen-tabbar a.lumen-active, .lumen-tabbar a.lumen-active svg { color: rgb(167, 155, 255) !important; }',
    '.lumen-tabbar a.lumen-active { filter: drop-shadow(0 0 6px rgba(124, 107, 255, 0.65)); }',

    'html.lumen-focus a[href="/reels/"], html.lumen-focus a[href^="/explore"] { display: none !important; }',
    'html.lumen-focus .lumen-suggested { display: none !important; }',

    '#lumen-toggle { border: 0; background: transparent; padding: 0; margin: 0; display: flex;',
    '  align-items: center; justify-content: center; min-width: 44px; min-height: 44px; cursor: pointer; }',
    '#lumen-toggle.in-bar { flex: 1 1 0; align-self: stretch; }',
    '#lumen-toggle.floating { position: fixed; right: 14px; bottom: 84px; z-index: 2147483646;',
    '  border-radius: 50%; background: rgba(14, 14, 18, 0.72); -webkit-backdrop-filter: blur(14px); }',
    '#lumen-toggle .ring { width: 22px; height: 22px; border-radius: 50%; box-sizing: border-box;',
    '  border: 2px solid rgba(255, 255, 255, 0.92); display: flex; align-items: center; justify-content: center;',
    '  transition: border-color .25s ease; }',
    '#lumen-toggle .core { width: 10px; height: 10px; border-radius: 50%; background: rgb(124, 107, 255);',
    '  box-shadow: 0 0 12px rgba(124, 107, 255, 0.9); transform: scale(0);',
    '  transition: transform .3s cubic-bezier(.2, .9, .3, 1.4); }',
    'html.lumen-focus #lumen-toggle .ring { border-color: rgb(167, 155, 255); }',
    'html.lumen-focus #lumen-toggle .core { transform: scale(1); }',

    '#lumen-toast { position: fixed; left: 50%; bottom: 84px; z-index: 2147483647; pointer-events: none;',
    '  transform: translate(-50%, 10px); opacity: 0; transition: opacity .2s ease, transform .25s ease;',
    '  background: rgba(20, 19, 28, 0.92); color: #fff; padding: 10px 16px; border-radius: 999px;',
    '  font: 600 14px ui-rounded, -apple-system, system-ui, sans-serif; white-space: nowrap;',
    '  border: 0.5px solid rgba(124, 107, 255, 0.45); -webkit-backdrop-filter: blur(16px); }',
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

  // ---------------------------------------------------------------
  // Viewport: real device width, no zoom-on-input, edge-to-edge.
  // ---------------------------------------------------------------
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

  // ---------------------------------------------------------------
  // Toast
  // ---------------------------------------------------------------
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

  // ---------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------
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

  // ---------------------------------------------------------------
  // "Use the app" / "Open app" banners and pop-ups
  // ---------------------------------------------------------------
  var APP_TEXT = /^(use the app|use app|open app|open the app|open instagram|get the app|get instagram|switch to the app|see this post in the app|continue in app|open in app)$/i;
  var APP_HREF = /apps\.apple\.com|itunes\.apple\.com|app\.link|^instagram:/i;
  var DISMISS = /^(not now|cancel|close|continue on web|stay on web|continue in browser)$/i;

  function hideAppPrompts() {
    var nodes = document.querySelectorAll('a, button, [role="button"], [role="link"]');
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (el.classList.contains('lumen-hide')) continue;
      var t = label(el);
      if (t.length > 40) continue;
      var href = el.getAttribute('href') || '';
      if (!APP_TEXT.test(t) && !APP_HREF.test(href)) continue;
      var box = fixedAncestor(el);
      // Remove a whole bar only when it is just a slim app banner;
      // otherwise remove the button alone and keep the header/nav.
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
      if (!/(in the app|open instagram|get the app|use the app|open app)/i.test(dlg.textContent || '')) continue;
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

  // ---------------------------------------------------------------
  // Bottom bar: find Instagram's fixed nav, restyle it, add the
  // focus-mode ring as its last item.
  // ---------------------------------------------------------------
  var tabbar = null;
  var startedAt = Date.now();

  function commonRow(bar) {
    var links = bar.querySelectorAll('a[href]');
    if (links.length < 2) return null;
    var last = links[links.length - 1];
    for (var n = links[0].parentElement; n && n !== bar.parentElement; n = n.parentElement) {
      if (n.contains(last)) return n;
    }
    return null;
  }

  function setupTabbar() {
    if (tabbar && document.contains(tabbar)) { markActive(); return; }
    tabbar = null;
    var cands = document.querySelectorAll('a[href="/"], a[href="/explore/"], a[href="/direct/inbox/"]');
    for (var i = 0; i < cands.length && !tabbar; i++) {
      var box = fixedAncestor(cands[i]);
      if (!box) continue;
      var r = box.getBoundingClientRect();
      if (r.bottom >= window.innerHeight - 4 && r.height < 140 && r.top > window.innerHeight / 2) tabbar = box;
    }
    if (!tabbar) {
      if (Date.now() - startedAt > 4000 && location.pathname === '/') placeToggle(null);
      return;
    }
    tabbar.classList.add('lumen-tabbar');
    var kids = tabbar.querySelectorAll('*');
    for (var k = 0; k < kids.length; k++) {
      var n = kids[k];
      if (n.tagName === 'IMG' || n.offsetHeight < 30) continue;
      var bg = getComputedStyle(n).backgroundColor;
      if (bg && bg !== 'transparent' && !/,\s*0\)$/.test(bg)) {
        n.style.setProperty('background-color', 'transparent', 'important');
      }
    }
    placeToggle(commonRow(tabbar));
    markActive();
  }

  function markActive() {
    if (!tabbar) return;
    var p = location.pathname;
    var links = tabbar.querySelectorAll('a[href]');
    for (var i = 0; i < links.length; i++) {
      var h = links[i].getAttribute('href');
      links[i].classList.toggle('lumen-active', h === p || (h !== '/' && p.indexOf(h) === 0));
    }
  }

  function placeToggle(row) {
    var btn = document.getElementById('lumen-toggle');
    if (!btn) {
      btn = document.createElement('button');
      btn.id = 'lumen-toggle';
      btn.type = 'button';
      btn.setAttribute('aria-label', 'Focus mode');
      btn.innerHTML = '<span class="ring"><span class="core"></span></span>';
      btn.addEventListener('click', function (e) {
        e.preventDefault();
        e.stopPropagation();
        toggleFocus();
      });
    }
    if (row) {
      if (btn.parentElement !== row) { btn.className = 'in-bar'; btn.style.display = ''; row.appendChild(btn); }
    } else if (!btn.parentElement && document.body) {
      btn.className = 'floating';
      document.body.appendChild(btn);
    }
  }

  // ---------------------------------------------------------------
  // Focus mode: hide Reels, Explore, suggested and sponsored posts.
  // ---------------------------------------------------------------
  function toggleFocus() {
    var on = !root.classList.contains('lumen-focus');
    root.classList.toggle('lumen-focus', on);
    try { localStorage.setItem(FOCUS_KEY, on ? '1' : '0'); } catch (e) {}
    post({ type: 'toggle' });
    window.__lumenToast(on ? 'Focus on' : 'Focus off');
    if (on) { markSuggested(); routeCheck(true); }
  }

  function markSuggested() {
    if (!root.classList.contains('lumen-focus')) return;
    var posts = document.querySelectorAll('article:not(.lumen-suggested)');
    for (var i = 0; i < posts.length; i++) {
      var head = (posts[i].textContent || '').slice(0, 400);
      if (/Suggested for you|Suggested posts|Sponsored/i.test(head)) posts[i].classList.add('lumen-suggested');
    }
  }

  var lastPath = '';
  function routeCheck(force) {
    var p = location.pathname;
    if (p === lastPath && !force) return;
    lastPath = p;
    markActive();
    var btn = document.getElementById('lumen-toggle');
    if (btn && btn.classList.contains('floating')) btn.style.display = p === '/' ? '' : 'none';
    if (root.classList.contains('lumen-focus') && (p === '/reels/' || p.indexOf('/explore') === 0)) {
      location.replace('/');
    }
  }

  // ---------------------------------------------------------------
  // Long-press a photo or video to save it to Photos.
  // ---------------------------------------------------------------
  var pressTimer = null, startX = 0, startY = 0;
  function cancelPress() { clearTimeout(pressTimer); pressTimer = null; }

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

  function saveAt(x, y) {
    var els = document.elementsFromPoint(x, y);
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (el.tagName !== 'IMG' && el.tagName !== 'VIDEO') continue;
      var r = el.getBoundingClientRect();
      if (r.width < 120 || r.height < 120) continue;
      if (el.tagName === 'VIDEO') {
        var src = el.currentSrc || el.src || '';
        if (/^https?:/.test(src)) post({ type: 'save', kind: 'video', url: src });
        else window.__lumenToast('This video can\u2019t be saved');
      } else {
        post({ type: 'save', kind: 'photo', url: bestFromSrcset(el) });
      }
      return;
    }
  }

  document.addEventListener('touchstart', function (e) {
    if (e.touches.length !== 1) { cancelPress(); return; }
    startX = e.touches[0].clientX;
    startY = e.touches[0].clientY;
    cancelPress();
    pressTimer = setTimeout(function () { pressTimer = null; saveAt(startX, startY); }, 550);
  }, { passive: true, capture: true });
  document.addEventListener('touchmove', function (e) {
    if (!pressTimer) return;
    var t = e.touches[0];
    if (Math.abs(t.clientX - startX) > 10 || Math.abs(t.clientY - startY) > 10) cancelPress();
  }, { passive: true, capture: true });
  document.addEventListener('touchend', cancelPress, { passive: true, capture: true });
  document.addEventListener('touchcancel', cancelPress, { passive: true, capture: true });

  // ---------------------------------------------------------------
  // Haptics on real taps of buttons, links and tabs.
  // ---------------------------------------------------------------
  var lastTap = 0;
  document.addEventListener('click', function (e) {
    if (!e.isTrusted || !e.target || !e.target.closest) return;
    var t = e.target.closest('button, [role="button"], a, [role="link"], [role="tab"]');
    if (!t || t.id === 'lumen-toggle') return;
    var now = Date.now();
    if (now - lastTap < 60) return;
    lastTap = now;
    post({ type: 'tap' });
  }, true);

  // ---------------------------------------------------------------
  // Keep everything applied as Instagram re-renders.
  // ---------------------------------------------------------------
  var pending = false;
  function tick() {
    try {
      ensureStyle();
      fixViewport();
      hideAppPrompts();
      setupTabbar();
      markSuggested();
      routeCheck(false);
    } catch (e) {}
  }
  function schedule() {
    if (pending) return;
    pending = true;
    setTimeout(function () { pending = false; tick(); }, 300);
  }
  new MutationObserver(schedule).observe(root, { childList: true, subtree: true });
  window.addEventListener('popstate', schedule);
  document.addEventListener('DOMContentLoaded', schedule);
  schedule();
})();
