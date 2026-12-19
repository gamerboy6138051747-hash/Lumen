// Lumen — IG Fingerprint Shield (mobile build)
// Injected by the app at document-start, before any Instagram JS runs.
(function () {
  'use strict';

  // Only run on Instagram properties.
  if (!/(^|\.)instagram\.com$/.test(location.hostname)) return;
  // Guard against double injection.
  if (window.__lumenShield) return;
  window.__lumenShield = true;

  // ------------------------------------------------------------------
  // Stable seeded PRNG: the fake fingerprint stays CONSISTENT across
  // visits (a stable profile looks more trustworthy than a random one).
  // The seed lives in this app's own storage — separate from Safari,
  // so it reads as a different device to Instagram.
  // ------------------------------------------------------------------
  const SEED_KEY = '__lumen_shield_seed__';
  let seed;
  try {
    seed = parseInt(localStorage.getItem(SEED_KEY), 10);
    if (!seed || isNaN(seed)) {
      seed = (Math.random() * 0xffffffff) >>> 0;
      localStorage.setItem(SEED_KEY, String(seed));
    }
  } catch (e) {
    seed = (Date.now() ^ 0x9e3779b9) >>> 0; // fallback if storage is blocked
  }

  function mulberry32(a) {
    return function () {
      a |= 0; a = (a + 0x6D2B79F5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  const rand = mulberry32(seed);

  // ------------------------------------------------------------------
  // Canvas fingerprint: invisible least-significant-bit noise so the
  // hash IG computes is fake but stable (same seed => same pattern).
  // ------------------------------------------------------------------
  function noiseImageData(imageData) {
    const d = imageData.data;
    for (let i = 0; i < d.length; i += 4) {
      if (rand() < 0.35) {
        d[i]     = (d[i]     + ((rand() * 2) | 0)) & 0xfe;
        d[i + 1] = (d[i + 1] + ((rand() * 2) | 0)) & 0xfe;
        d[i + 2] = (d[i + 2] + ((rand() * 2) | 0)) & 0xfe;
      }
    }
    return imageData;
  }

  const origGetImageData = CanvasRenderingContext2D.prototype.getImageData;
  CanvasRenderingContext2D.prototype.getImageData = function (x, y, w, h) {
    const img = origGetImageData.call(this, x, y, w, h);
    try { return noiseImageData(img); } catch (e) { return img; }
  };

  // toDataURL / toBlob do NOT call getImageData internally — patch them too.
  function shieldCanvas(canvas) {
    try {
      const ctx = canvas.getContext('2d');
      if (!ctx || !canvas.width || !canvas.height) return;
      const img = origGetImageData.call(ctx, 0, 0, canvas.width, canvas.height);
      noiseImageData(img);
      ctx.putImageData(img, 0, 0);
    } catch (e) { /* tainted or WebGL canvas — skip */ }
  }

  const origToDataURL = HTMLCanvasElement.prototype.toDataURL;
  HTMLCanvasElement.prototype.toDataURL = function (...args) {
    shieldCanvas(this);
    return origToDataURL.apply(this, args);
  };

  const origToBlob = HTMLCanvasElement.prototype.toBlob;
  HTMLCanvasElement.prototype.toBlob = function (callback, ...args) {
    shieldCanvas(this);
    return origToBlob.call(this, callback, ...args);
  };

  // ------------------------------------------------------------------
  // WebGL: report the generic string every iOS WebKit already uses.
  // It carries no device-specific info, so it can't link you to a
  // previous account on this hardware.
  // ------------------------------------------------------------------
  const VENDOR   = 'Apple Inc.';
  const RENDERER = 'Apple GPU';
  function shieldWebGLProto(proto) {
    if (!proto) return;
    const origGetParameter = proto.getParameter;
    proto.getParameter = function (p) {
      // UNMASKED_VENDOR_WEBGL = 0x9245, UNMASKED_RENDERER_WEBGL = 0x9246
      if (p === 0x9245) return VENDOR;
      if (p === 0x9246) return RENDERER;
      return origGetParameter.call(this, p);
    };
  }
  shieldWebGLProto(window.WebGLRenderingContext && WebGLRenderingContext.prototype);
  shieldWebGLProto(window.WebGL2RenderingContext && WebGL2RenderingContext.prototype);

  // ------------------------------------------------------------------
  // Screen: report the most common modern iPhone signature
  // (390x844 @3x — iPhone 12/13/14 class). Normalizes your profile to
  // a mass-market device instead of your exact hardware.
  // ------------------------------------------------------------------
  const SCREEN_W = 390, SCREEN_H = 844;
  function overrideGetter(obj, prop, value) {
    try {
      Object.defineProperty(obj, prop, { get: () => value, configurable: true });
    } catch (e) {}
  }
  overrideGetter(screen, 'width', SCREEN_W);
  overrideGetter(screen, 'height', SCREEN_H);
  overrideGetter(screen, 'availWidth', SCREEN_W);
  overrideGetter(screen, 'availHeight', SCREEN_H);
  overrideGetter(screen, 'colorDepth', 30); // iOS panels report 30-bit in practice
  overrideGetter(window, 'devicePixelRatio', 3);

  // ------------------------------------------------------------------
  // Navigator: generic hardware values. deviceMemory is only touched if
  // the platform exposes it (iOS Safari doesn't — defining it would be
  // itself a tell).
  // ------------------------------------------------------------------
  overrideGetter(Navigator.prototype, 'hardwareConcurrency', 6);
  try {
    if ('deviceMemory' in Navigator.prototype) {
      Object.defineProperty(Navigator.prototype, 'deviceMemory', {
        get: () => 4, configurable: true
      });
    }
  } catch (e) {}
  try {
    Object.defineProperty(Navigator.prototype, 'languages', {
      get: () => ['en-US', 'en'], configurable: true
    });
  } catch (e) {}

  // ------------------------------------------------------------------
  // Battery API: fake it.
  // ------------------------------------------------------------------
  if (navigator.getBattery) {
    navigator.getBattery = function () {
      return Promise.resolve({
        level: 0.63, charging: false, chargingTime: Infinity, dischargingTime: 4 * 3600,
        addEventListener() {}, removeEventListener() {}
      });
    };
  }

  // ------------------------------------------------------------------
  // AudioContext fingerprint: subtle noise on analyser reads.
  // ------------------------------------------------------------------
  try {
    if (window.AnalyserNode) {
      const origGetFloat = AnalyserNode.prototype.getFloatFrequencyData;
      AnalyserNode.prototype.getFloatFrequencyData = function (array) {
        origGetFloat.call(this, array);
        for (let i = 0; i < array.length; i++) {
          if (rand() < 0.2) array[i] += (rand() - 0.5) * 0.001;
        }
      };
    }
  } catch (e) {}

  // NOTE: timezone and platform are intentionally left alone —
  // Asia/Singapore + iPhone are shared by millions, and changing the TZ
  // would visibly break DM timestamps.
})();