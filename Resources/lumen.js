// Lumen UI layer (v5), injected at document-start after window.__lumenConfig.
// Theme, app-banner removal, native tab bar bridge, reels data for the
// native player, focus mode, long-press save/share, pinch-to-zoom, DM
// keyboard polish, haptics and a light page-load indicator.
(function () {
  'use strict';
  if (!/(^|\.)instagram\.com$/.test(location.hostname)) return;
  if (window.__lumenUI) return;
  window.__lumenUI = true;

  var root = document.documentElement;
  var cfg = window.__lumenConfig || {};
  var active = true;

  // The hidden page that feeds the native reels player.
  var feeder = /[?&]lumen_feeder=1/.test(location.search);
  try {
    if (feeder) sessionStorage.setItem('__lumen_feeder', '1');
    else feeder = sessionStorage.getItem('__lumen_feeder') === '1';
  } catch (e) {}

  function post(msg) {
    try { window.webkit.messageHandlers.lumen.postMessage(msg); } catch (e) {}
  }

  // ---------------------------------------------------------------
  // Settings from the native side (accent, focus, card feed).
  // ---------------------------------------------------------------
  function applyConfig(c) {
    cfg = c || {};
    root.classList.add('lumen');
    root.classList.toggle('lumen-focus', !!cfg.focus);
    root.classList.toggle('lumen-cards', cfg.cards !== false);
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

  // ---------------------------------------------------------------
  // Reels: read reel info (video link, creator, caption, counts) from
  // the responses Instagram's own page receives, for the native player.
  // ---------------------------------------------------------------
  var reelSeen = {};
  function reelFrom(m) {
    var vv = m.video_versions.slice().sort(function (a, b) { return (b.width || 0) - (a.width || 0); });
    var pick = vv.filter(function (v) { return (v.width || 0) <= 1080; })[0] || vv[0];
    if (!pick || !pick.url) return null;
    var cands = (m.image_versions2 && m.image_versions2.candidates) || [];
    var user = m.user || m.owner || {};
    return {
      code: m.code,
      id: String(m.pk || m.id || '').split('_')[0],
      video: pick.url,
      poster: cands[0] ? cands[0].url : '',
      user: user.username || '',
      avatar: user.profile_pic_url || '',
      caption: (m.caption && m.caption.text) || '',
      likes: m.like_count || 0,
      comments: m.comment_count || 0,
      liked: !!m.has_liked
    };
  }
  function scanForReels(obj, out, depth) {
    if (!obj || typeof obj !== 'object' || depth > 40) return;
    if (Array.isArray(obj)) {
      for (var i = 0; i < obj.length; i++) scanForReels(obj[i], out, depth + 1);
      return;
    }
    if (typeof obj.code === 'string' && obj.video_versions && obj.video_versions.length) {
      var item = reelFrom(obj);
      if (item && !reelSeen[item.code]) { reelSeen[item.code] = 1; out.push(item); }
      return;
    }
    for (var k in obj) {
      if (Object.prototype.hasOwnProperty.call(obj, k)) {
        var v = obj[k];
        if (v && typeof v === 'object') scanForReels(v, out, depth + 1);
      }
    }
  }
  function handleBody(text) {
    if (!text || text.indexOf('video_versions') === -1) return;
    var chunks = text.replace(/^for \(;;\);/, '').split('\n');
    var found = [];
    for (var i = 0; i < chunks.length; i++) {
      var c = chunks[i].trim();
      if (!c) continue;
      try { scanForReels(JSON.parse(c), found, 0); } catch (e) {}
    }
    if (found.length) post({ type: 'reels', items: found });
  }
  function isApiURL(u) {
    u = String(u || '');
    return /\/graphql|\/api\//.test(u) && !/fbcdn|\.mp4/.test(u);
  }
  if (feeder) {
    var origFetch = window.fetch;
    if (origFetch) {
      window.fetch = function (input) {
        var p = origFetch.apply(this, arguments);
        var u = input && input.url ? input.url : input;
        if (isApiURL(u)) {
          p.then(function (res) {
            try { res.clone().text().then(handleBody, function () {}); } catch (e) {}
          }, function () {});
        }
        return p;
      };
    }
    var xOpen = XMLHttpRequest.prototype.open;
    var xSend = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      this.__lumenURL = url;
      return xOpen.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function () {
      if (isApiURL(this.__lumenURL)) {
        this.addEventListener('load', function () {
          try { if (this.responseType === '' || this.responseType === 'text') handleBody(this.responseText); } catch (e) {}
        });
      }
      return xSend.apply(this, arguments);
    };
    // Reels already in the first page load.
    document.addEventListener('DOMContentLoaded', function () {
      var scripts = document.querySelectorAll('script[type="application/json"]');
      for (var i = 0; i < scripts.length; i++) {
        var t = scripts[i].textContent || '';
        if (t.indexOf('video_versions') !== -1) handleBody(t);
      }
    });
    // The hidden page never plays anything itself.
    document.addEventListener('play', function (e) {
      try { e.target.muted = true; e.target.pause(); } catch (x) {}
    }, true);
  }
  // Ask Instagram for more reels by scrolling the hidden page to its end.
  window.__lumenReelMore = function () {
    var v = document.querySelector('video');
    var n = v ? v.parentElement : null;
    while (n && n !== document.body) {
      var s = getComputedStyle(n);
      if (/(auto|scroll)/.test(s.overflowY) && n.scrollHeight > n.clientHeight + 10) break;
      n = n.parentElement;
    }
    var target = (n && n !== document.body) ? n : (document.scrollingElement || root);
    target.scrollTop = target.scrollHeight;
  };
  // Press Instagram's own like button on a post page.
  window.__lumenLikeHere = function (want) {
    var svgs = document.querySelectorAll('svg[aria-label="Like"], svg[aria-label="Unlike"]');
    if (!svgs.length) return 'missing';
    var first = svgs[0];
    var isLiked = first.getAttribute('aria-label') === 'Unlike';
    if (isLiked === !!want) return 'already';
    var btn = first.closest('[role="button"], button') || first.parentElement;
    btn.click();
    return 'done';
  };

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
  var prog = null, progRunning = false, sawMutation = false, progSettle = null, progCap = null;
  function startProgress() {
    if (!document.body) return;
    if (!prog) { prog = document.createElement('div'); prog.id = 'lumen-progress'; }
    if (!prog.isConnected) document.body.appendChild(prog);
    prog.className = '';
    void prog.offsetWidth;
    prog.className = 'run';
    progRunning = true;
    sawMutation = false;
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
    if (active && !feeder) startProgress();
    requestAnimationFrame(function () { routeCheck(false); });
    return out;
  };
  window.addEventListener('popstate', function () {
    if (active && !feeder) startProgress();
    requestAnimationFrame(function () { routeCheck(false); });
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
    if (!feeder && root.classList.contains('lumen-focus') && (p === '/reels/' || p.indexOf('/explore') === 0)) {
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
    var el = mediaAt(startX, startY);
    if (!el) return;
    suppressUntil = Date.now() + 800;
    if (el.tagName === 'VIDEO') {
      var src = el.currentSrc || el.src || '';
      if (/^https?:/.test(src)) post({ type: 'save', kind: 'video', url: src });
      else window.__lumenToast('This video can\u2019t be saved here');
    } else {
      post({ type: 'save', kind: 'photo', url: bestFromSrcset(el) });
    }
  }

  document.addEventListener('touchstart', function (e) {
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
  function tick() {
    try {
      ensureStyle();
      if (!active || feeder) return;
      fixViewport();
      hideAppPrompts();
      markSuggested();
      routeCheck(false);
      reportChrome(false);
    } catch (e) {}
  }
  function schedule() {
    if (pending) return;
    pending = true;
    setTimeout(function () { pending = false; tick(); }, 400);
  }
  new MutationObserver(function () {
    if (progRunning) {
      sawMutation = true;
      clearTimeout(progSettle);
      progSettle = setTimeout(finishProgress, 350);
    }
    schedule();
  }).observe(root, { childList: true, subtree: true });
  document.addEventListener('DOMContentLoaded', schedule);
  window.addEventListener('resize', schedule);
  schedule();
})();
