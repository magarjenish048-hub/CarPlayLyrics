# CarPlayLyrics — Build & Development Specification for OpenCode

## 1. Project Overview
- **Goal:** Personal-use iOS app for **iPhone 15** running **iOS 26+** that displays time-synced song lyrics on **wireless CarPlay**.
- **Music Sources:** Apple Music (native `MPMusicPlayerController`) and Spotify (manual test field built in; Spotify Web API PKCE OAuth optional enhancement).
- **Distribution:** Personal sideloading only (**$0** cost, no App Store submission).
- **Host OS Constraint:** User is on **Windows (no Mac)**. Code must compile in the cloud via **GitHub Actions (`macos-latest`)** using `xcodegen` and output an unsigned `.ipa` for **SideStore** (auto-refreshing 7-day free Apple ID signature over Wi-Fi).

## 2. Why Live Activities / Widgets (Not a CarPlay Audio App)
Apple's CarPlay audio guidelines prohibit displaying song lyrics in a full-screen CarPlay audio template (`CPTemplateApplicationScene`), and entitlements are gated. On **iOS 26+**, **CarPlay supports Live Activities and Widgets** wirelessly without needing a CarPlay audio entitlement.

## 3. UI & Safety UX Guidelines
- **Glanceable & High-Contrast:** CarPlay lyrics are read at arm's length while driving.
  - Background: dark/black translucent (`.black.opacity(0.9)`).
  - Active lyric line: bold, white, max 2 lines (`.headline.weight(.bold)`).
  - Next lyric line: muted white (`0.65` opacity), max 1 line (`.subheadline`).
  - Accent color: `.cyan` for active playback indicator.
- **No scrolling walls of text:** Show only the current line + optional next line preview.
- **Dynamic Island:**
  - Compact leading: music note icon.
  - Compact trailing: truncated current lyric line.
  - Expanded center: current line + next line.
- **iPhone 15 Companion UI:** Clean SwiftUI screen showing:
  - Current track title & artist.
  - Live preview card (ultra-thin material) with current & next lyric line.
  - Prominent Start / Stop CarPlay Sync button.
  - Manual Track Test section (Song Title + Artist Name) to test Spotify/any track via LRCLIB without OAuth.

## 4. Architecture & File Structure
```text
CarPlayLyrics/
├── OPENCODE_PROMPT.md                    # This specification for OpenCode
├── .github/workflows/build-ipa.yml       # Cloud macOS build -> unsigned IPA artifact
├── project.yml                           # XcodeGen spec (main app + widget extension)
├── CarPlayLyrics/
│   ├── Info.plist                        # Permissions & Live Activities flags
│   ├── CarPlayLyricsApp.swift            # SwiftUI entry point & companion UI
│   ├── LyricsModels.swift                # LyricLine & LyricsActivityAttributes
│   ├── LyricsService.swift               # Free LRCLIB API client & LRC parser
│   └── NowPlayingManager.swift           # Apple Music observer + ActivityKit updater
└── CarPlayLyricsWidget/
    ├── Info.plist                        # WidgetKit extension plist
    ├── CarPlayLyricsWidgetBundle.swift   # WidgetBundle entry point
    └── LyricsLiveActivity.swift          # ActivityConfiguration (CarPlay + Dynamic Island)
```

## 5. Free Lyrics API (LRCLIB)
- Endpoint: `GET https://lrclib.net/api/get?track_name=<title>&artist_name=<artist>`
- No API key required, $0 cost.
- Returns `syncedLyrics` (`.lrc` format `[MM:SS.xx] line`) and `plainLyrics` fallback.
- If `syncedLyrics` is missing, fall back to `plainLyrics` spaced every 4 seconds.

## 6. Deployment Workflow (Windows -> GitHub Actions -> iPhone 15)
1. Initialize git repo inside `CarPlayLyrics/`, commit all files, push to GitHub branch `main`.
2. Open the **Actions** tab on GitHub and wait for **Build CarPlayLyrics IPA** to finish (~3 min).
3. Download the `CarPlayLyrics-IPA` artifact and unzip it to get `CarPlayLyrics.ipa`.
4. Install `CarPlayLyrics.ipa` on the iPhone 15 using **SideStore** (free Apple ID, auto-refreshes over Wi-Fi every 7 days).
5. On iPhone 15: **Settings -> General -> CarPlay -> [Your Car] -> Live Activities** and verify **CarPlay Lyrics** is enabled.
6. Optional: Create an iOS Shortcuts Automation (`When CarPlay Connects` -> `Open App: CarPlay Lyrics`).

## 7. Suggested Next Tasks for OpenCode
- Add **automatic Spotify playback detection** via Spotify Web API (PKCE OAuth flow, no client secret stored in app).
- Add **local disk caching** of fetched `.lrc` lyrics so replayed tracks work offline.
- Add **manual timestamp offset slider** (`-2.0s` to `+2.0s`) for tracks whose lyrics are slightly early/late.
- Add an **iOS 26 Home/CarPlay Widget** (`StaticConfiguration`) alongside the Live Activity so it can be pinned directly into the CarPlay widget stack.
- Verify `project.yml` and `.github/workflows/build-ipa.yml` build cleanly on GitHub Actions `macos-latest`.

## 8. Aesthetic UI Specification
See **`UI_SPEC.md`** in the repository root for the full **Midnight Cockpit** OLED design system, color/typography tokens, component layouts, state visuals, and verification checklist.

## 9. Critical Engineering & Real-World Driving Additions
Implement these five items before final build so the app works reliably in a real car:

1. **CarPlay Live Activity Layout (`supplementalActivityFamilies`)**
   - CarPlay Live Activities default to Dynamic Island-style presentations unless opted into the CarPlay/small family via `.supplementalActivityFamilies([.small])` on the `ActivityConfiguration`.
   - Keep the CarPlay Live Activity **purely passive** (read-only text/status icons) — interactive buttons and toggles inside Live Activities do not perform actions on CarPlay.

2. **Local Disk Caching (`.lrc`)**
   - Cache fetched LRCLIB responses as local JSON/text files inside the app's `Caches` (or `Application Support`) directory keyed by normalized `artist|title`.
   - Check cache before hitting LRCLIB so replayed tracks load instantaneously and still work when cell service drops mid-drive.

3. **Background Keep-Alive & Recovery**
   - iOS suspends `Timer` updates shortly after locking the iPhone or switching to Maps/Waze.
   - Implement `scenePhase` recovery so lyrics immediately re-sync when returning to the foreground, plus an optional silent audio session / background playback mode toggle (with clear user notice) or iOS Shortcuts automation so updates keep flowing while driving.

4. **Automatic Spotify Playback Detection (PKCE OAuth)**
   - Add a **Spotify Web API** client using the **OAuth 2.0 Authorization Code Flow with PKCE** (no client secret stored in the app).
   - Poll `GET https://api.spotify.com/v1/me/player/currently-playing` when Apple Music is not active, and map `item.name`, `item.artists[0].name`, and `progress_ms` into `NowPlayingManager`.

5. **In-Car & iPhone Setup Checklist (`README.md`)**
   - Create a concise `README.md` with the real-world gotchas that hide Live Activities on CarPlay (see Section 10 below).

## 10. In-Car Setup Gotchas (Include in `README.md`)
- **CarPlay Screen Settings:** On the car's CarPlay display, open **Settings → Live Activities** and toggle **On**, and ensure **Suggestions in CarPlay** is enabled.
- **Driving Focus:** If **Driving Focus** activates automatically when connecting to CarPlay, it can suppress non-essential Live Activities on the dashboard. Allow **CarPlay Lyrics** in Driving Focus or disable automatic suppression.
- **iPhone Live Activities:** On iPhone 15, go to **Settings → Apps → CarPlay Lyrics** and verify **Live Activities** is enabled.
