# AFTERGLOW (CarPlayLyrics) — Personal Setup & In-Car Checklist

A free ($0), personal-use iOS 26+ app that displays time-synced lyrics on **wireless CarPlay** using **Live Activities**, with a cinematic **Concept C** companion UI.

## Features
- **Concept C design** — blurred album-art backdrop, ambient tint derived from the artwork's average color, minimal controls, 4-tab shell: **Now Playing / Lyrics / Library / Settings**.
- **Library tab** — authorized on-device media list (`MPMediaQuery`, local-only) with search; tap a song to queue, play and sync it instantly.
- **CarPlay Live Activities** via `.supplementalActivityFamilies([.small])` + Dynamic Island layouts.
- **CarPlay dashboard + Home Screen widget** — `LyricsWidget` reads a shared snapshot over an App Group and pre-computes one timeline entry per upcoming lyric change, so it advances with the song at zero reload-budget cost. Shows album art; "Show upcoming line" is user-toggleable.
- **Tested sync engine** — `LyricsSyncEngine` is pure, unit-tested logic (line selection, offset, pause/seek, malformed data); CI runs `xcodebuild test` on every push.
- **Local `.lrc` import** — Settings → *Import Lyrics (.lrc)* stores a file on-device for the current song; works fully offline (spec-preferred fallback).
- **Offline `.lrc` disk cache** — lyrics are cached in `Caches/LyricsCache/` keyed by `artist|title`, so replayed tracks load instantly and work with no cell service.
- **Sync offset slider** (`-2.0s` … `+2.0s`, `0.1s` steps) for tracks whose lyrics run early/late.
- **Background recovery** — `scenePhase` restarts the sync timer and re-syncs the current line the moment you return to the app (after Maps/Waze/lock screen).
- **Spotify playback detection (PKCE OAuth)** — no client secret stored; used automatically when Apple Music isn't playing (best-effort sync, labeled in UI).

## Docs
- `docs/PROJECT_AUDIT.md` — what exists, what works, sync reliability root causes.
- `docs/IMPLEMENTATION_PLAN.md` — the 8 phases, files changed, blockers.
- `docs/ZERO_COST_AUDIT.md` — full $0 dependency/service ledger.

## Build & Sideload (Windows, No Mac)
1. Push this folder to a GitHub repository on branch `main`.
2. Open the **Actions** tab on GitHub and wait for **Build CarPlayLyrics IPA** to finish (~3 min).
3. Download the `CarPlayLyrics-IPA` artifact and unzip it to get `CarPlayLyrics.ipa`.
4. Install `CarPlayLyrics.ipa` on your iPhone 15 using **SideStore** (free Apple ID, refreshes every 7 days over Wi-Fi).

## Spotify Setup (optional, free)
1. <https://developer.spotify.com/dashboard> → Create an app.
2. Add Redirect URI: `carplaylyrics://callback`
3. Copy the **Client ID** into `SpotifyConfig.clientID` in `CarPlayLyrics/SpotifyService.swift`.
4. Push → rebuild → tap **Connect Spotify** in the app (browser sign-in, PKCE, no secret).

## Critical In-Car & iPhone Settings Checklist
If the lyrics card doesn't appear on your CarPlay screen, check these three settings:
- **On the CarPlay Display:** Open **Settings → Live Activities** → toggle **On**, and make sure **Suggestions in CarPlay** is enabled.
- **Driving Focus:** If **Driving Focus** turns on automatically in your car, it can hide non-essential Live Activities. Either add **CarPlay Lyrics** to the allowed apps in Driving Focus or adjust your Focus settings.
- **On iPhone 15:** Open **Settings → Apps → CarPlay Lyrics** and verify **Live Activities** is turned **On**.

## Optional Auto-Launch Shortcut
1. Open the **Shortcuts** app → **Automation** → **+**.
2. Choose **CarPlay** → **Is Connected** → **Run Immediately**.
3. Add action: **Open App** → **CarPlay Lyrics**.
