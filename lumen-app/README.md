# Lumen — a private Instagram wrapper for iPhone

A minimal, dark, aesthetic iOS app that runs Instagram in a hardened web view:

- **Fingerprint shield baked in** (`Resources/shield.js`) — injected at document-start, before any Instagram JS runs. Fakes canvas/WebGL/screen/navigator/battery/audio signals with a *stable* fake profile stored in the app's own storage (separate from Safari), so it reads as a different device to Instagram.
- **Clean session** — its own cookie jar, isolated from Safari and the native app.
- **Aesthetic** — black splash with violet glow + ring motif, custom icon, edge-to-edge dark UI, autoplaying inline reels video.
- **Best-effort DM alerts** — polls Instagram's private inbox endpoint with your web-view session cookies and fires a local notification when unread count rises (background timing is iOS-controlled; guaranteed on foreground).

## Install — Path A: you have a Mac (easiest)

```bash
brew install xcodegen
cd lumen-app
xcodegen generate
open Lumen.xcodeproj
```

In Xcode: select the **Lumen** target → Signing & Capabilities → pick your Apple ID (free account works) → change the bundle id if it collides → plug in iPhone → press Run.

Free Apple ID = app expires after 7 days; re-run from Xcode to refresh (or install SideStore afterwards for wireless auto-refresh).

## Install — Path B: no Mac (uses your Windows PC, free)

1. Create a GitHub repo, upload everything inside `lumen-app/` as the repo root (keep the `.github` folder!).
2. GitHub Actions builds it automatically (~3 min). Download the **Lumen-ipa** artifact from the workflow run.
3. Unzip → you get `Lumen-unsigned.ipa`.
4. Install with [Sideloadly](https://sideloadly.io) or AltServer (Windows): connect iPhone, drag the IPA in, sign with your Apple ID, install.

Same 7-day expiry rule as Path A unless you set up SideStore/AltStore refresh.

## First launch rules (ban hygiene)

- Log into your **new account** inside the app — email + password only, never "Continue with Google", never link Facebook.
- The app's session is separate from your Safari PWA; that's fine (accounts live on multiple devices normally). Pick ONE as primary — recommend this app — and keep the PWA logged out or as backup.
- Never log into the **native** Instagram app on this iPhone with this account. That device ID hosted two bans.
- Follow the warm-up rules: passive browsing first 48h, then max ~5–10 follows/day ramping over 2 weeks.

## Tweaking

- App name / bundle id: `project.yml` (`INFOPLIST_KEY_CFBundleDisplayName`, `PRODUCT_BUNDLE_IDENTIFIER`).
- Icon: replace `Resources/Assets.xcassets/AppIcon.appiconset/Icon.png` (1024×1024).
- Shield values: `Resources/shield.js` — screen size, WebGL strings, noise levels all commented.