# Verse (CarPlayLyrics) — Personal Setup & In-Car Checklist

**Version 4.1 (build 8)** — a free ($0), personal-use iOS 26+ app that displays time-synced lyrics on **wireless CarPlay** using **Live Activities**, with a cinematic **Concept C** companion UI.

> Version source of truth: `project.yml` (`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`).
> README, release notes and the `v4.1` tag all state the same 4.1 / build 8.

## Features
- **Concept C design** — blurred album-art backdrop, ambient tint derived from the artwork's average color, minimal controls, 4-tab shell: **Now Playing / Lyrics / Library / Settings** (floating pill tab bar, unchanged).
- **Adaptive sync engine** — pure, unit-tested `LyricsSyncEngine`: line selection, offset, monotonic position anchor, 1.5s seek vs drift classification, and wake scheduling that fires just before the next lyric line, slows down mid-line, and stops entirely while paused (no timer when paused).
- **Live Activity throttling** — the Live Activity updates only on line change or play/pause (plus the upcoming-line toggle); never on a fixed timer.
- **Library tab** — authorized on-device media list (`MPMediaQuery`, local-only) with search; tap a song to queue, play and sync it instantly.
- **CarPlay Live Activities** via `.supplementalActivityFamilies([.small])` + Dynamic Island layouts.
- **Two CarPlay widgets (v4.1)** — **Verse Current** (the current line, huge) and **Verse Next** (the next two lines, dimmer) read one shared App Group snapshot and render the **same precomputed timeline offset by line index**, so they always show simultaneous, different lines and can never duplicate one. The timeline precomputes the **whole remaining song** (capped at 120 entries) from a monotonic playback anchor, so WidgetKit advances the lines with **no app running — lyrics keep moving while the iPhone is locked**. Both widgets auto-fit text per line (Current 28–32pt, Next 20–22pt, 2 lines, `minimumScaleFactor`) so realistic lyrics scale down instead of ellipsizing. "Show upcoming line" is user-toggleable; the Verse Current kind name is unchanged, so existing placements survive an install-over.
- **Lyrics matching** — exact LRCLIB lookup first, junk-suffix cleanup (`(Official Video)`, `[Lyrics]`, `| …`, smart quotes), romanization-variant matching for Hindi/Punjabi titles (ph/f, v/w, j/z, aa/a…), scored search fallback using title/artist similarity **+ duration closeness** (Apple Music supplies duration; see limits).
- **Sync confidence indicator** — the Now Playing screen shows **Synced** (exact match) or **Approx match** (metadata-scored pick) as a badge, plus a **Sync ±x.xs badge** whenever a manual offset is active.
- **Negative cache** — a track with no lyrics is not re-searched on every play (7 days); manual Retry / Manual Lookup always bypasses it.
- **Tested sync engine + widgets** — CI runs `xcodebuild test` on every push (60+ tests incl. widget timeline generation, pause/resume/seek, schema-v1 install-over migration, font-fit geometry at 320/393/430pt and large Dynamic Type).
- **Local `.lrc` import** — Settings → *Import Lyrics (.lrc)* stores a file on-device for the current song; works fully offline (spec-preferred fallback).
- **Offline `.lrc` disk cache** — lyrics cached in `Caches/LyricsCache/`, keyed by `artist|title`, capped at 200 entries / 10 MB (oldest evicted first); replayed tracks load instantly with no cell service.
- **Sync offset slider** (`-2.0s` … `+2.0s`, `0.1s` steps) for tracks whose lyrics run early/late — visible on screen as a badge, not only in Settings.
- **Background recovery** — returning to the app (after Maps/Waze/lock screen) re-syncs immediately from the monotonic anchor.
- **Spotify playback detection (PKCE OAuth)** — no client secret stored; used automatically when Apple Music isn't playing (best-effort sync, labeled in UI).

## Build & Sideload (Windows, No Mac)
1. Push this folder to a GitHub repository on branch `main`.
2. Open the **Actions** tab on GitHub and wait for **Build CarPlayLyrics IPA** to finish (~3 min). The workflow **fails** if the IPA is missing `Assets.car`, `AppIcon60x60@2x/@3x` icon renditions, the widget `.appex`, the entitlements/App Group, or **both widget kinds** (`Verse Current` + `Verse Next` in the widget binary).
3. Download the `CarPlayLyrics-IPA` artifact and unzip it to get `CarPlayLyrics.ipa`.
4. Install `CarPlayLyrics.ipa` on your iPhone using **SideStore** (free Apple ID, refreshes every 7 days over Wi-Fi).

## Installing this update OVER the existing app (important)
- Install with the **same Apple ID** and **the same SideStore** as the current install.
- **Install over the existing app — do NOT delete it first.** Same bundle IDs (`com.personal.carplaylyrics` + widget + App Group), so settings, favourites, offsets and imported lyrics are preserved.
- If the old **AFTERGLOW**-era icon is still cached on the Home Screen, **restart the iPhone once** — the new Verse icon appears after the restart.
- After installing, add **BOTH widgets**: iPhone → **Settings → General → CarPlay → your car → Widgets** (or the CarPlay Widgets page in iOS 26) → add **Verse Current** *and* **Verse Next**. Existing Verse Current placements are kept (same widget kind); Verse Next is new and must be added once. If an old widget icon looks stale, remove it and add it again.
- Free signing keeps refreshing on the usual **7-day cycle** (see `SIDESTORE_TROUBLESHOOTING.md`).

## Spotify Setup (optional, free)
1. <https://developer.spotify.com/dashboard> → Create an app.
2. Add Redirect URI: `carplaylyrics://callback`
3. Copy the **Client ID** into `SpotifyConfig.clientID` in `CarPlayLyrics/SpotifyService.swift`.
4. Push → rebuild → tap **Connect Spotify** in the app (browser sign-in, PKCE, no secret).

## Critical In-Car & iPhone Settings Checklist
If the lyrics card doesn't appear on your CarPlay screen, check these:
- **On the CarPlay display:** **Settings → Live Activities** → toggle **On**, and make sure **Suggestions in CarPlay** is enabled.
- **Driving Focus:** if Driving Focus turns on automatically in your car, add **Verse** to its allowed apps (or adjust the Focus).
- **On iPhone:** **Settings → Apps → Verse** → **Live Activities** turned **On**.
- **Widget:** **Settings → General → CarPlay → your car → Widgets** → add the Verse widget.
- **Dashboard:** play a song in the app, then confirm the current line appears on the CarPlay Dashboard, the next line is visible, and pause/seek snap correctly.

## Optional Auto-Launch Shortcut (auto-start)
1. Open the **Shortcuts** app → **Automation** → **+**.
2. Choose **CarPlay** → **Is Connected** → **Run Immediately**.
3. Add action: **Open App** → **Verse**.

## Battery Checklist (what the app does, and what you can do)
Done by the app:
- **No timer while paused** — the single wake timer is one-shot and is cancelled whenever playback pauses.
- **Boundary-based wakes** — fast only just before the next lyric line (≥0.1s), capped at 1.0s mid-line, 2.5s probe only while waiting for a track.
- **Live Activity / widget writes are signature-batched** — no per-tick disk or reload-budget spend.
- **Spotify polled at most every 2s and only while playing**; position extrapolates monotonically between polls.
- **Artwork downscaled to 256×256 JPEG** before storage, widget snapshot and colour extraction.
- **Bounded caches** (lyrics 200 entries/10 MB; negative cache 7-day TTLs only).
- **Animations pause** with Reduce Motion, with the animations toggle off, and equalizer bars stop when not playing.

You can:
- Turn **animations off** (Settings) for maximum savings — lyrics and controls keep working.
- Use **Driving Mode** (manual toggle) in the car: huge lyric, minimal controls, nothing to scroll.

## Honest Limits (read this)
- **No full-screen custom CarPlay UI on a free Apple ID.** Live Activity + widget are the CarPlay surfaces. Nothing more is promised.
- **The Live Activity card cannot update while the iPhone is locked.** ActivityKit has no free scheduled local updates and there is no push server, so the Dashboard/lock-screen card only refreshes while the app is awake (line change, play-pause, screen event). **The two widgets are the locked-phone path**: their timelines are precomputed and WidgetKit advances them with no app running.
- **Spotify pause → resume gap:** while Spotify is paused no timer runs (by design). Apple Music wakes on its playback notifications; **Spotify playback picked up after a pause is reflected on the next app/scene event** (screen on, app opened, line change). Position while paused stays frozen and correct.
- **Spotify duration is unavailable**, so duration-based match scoring applies to Apple Music only; Spotify matching relies on title/artist.
- **@3x icon note:** Xcode 26.3 compiles the @3x app-icon rendition *into* `Assets.car` instead of emplacing a standalone `AppIcon60x60@3x.png` (same as reference IPAs from SideStore/AltStore and our v1.5). The CI verification step checks the standalone PNG first, then the rendition inside `Assets.car`, and fails if neither exists.
- **Lyric type sizes are fixed** (giant lyric design), scaled by the in-app A−/A+ slider rather than system Dynamic Type; surrounding UI scales and all layout is geometry-tested at 320/393/430pt including accessibility text sizes.
- **Widget refresh is system-limited** — iOS decides when timelines reload; Verse 4.1 works within that by precomputing the whole remaining song (120-entry cap) and only spending a reload on real state changes (line set, play/pause, seek, track change, artwork). A wall-clock jump while locked falls back safely; a reboot falls back to wall-clock extrapolation of the last write.
- **Skipped in 4.0 (deliberate, per stop conditions):** LRC tap-timing editor, candidate picker, automatic Driving Mode detection (manual toggle kept — CarPlay-screen detection would be unreliable across external displays).

## Docs
- `docs/PROJECT_AUDIT.md` — what exists, what works, sync reliability root causes.
- `docs/IMPLEMENTATION_PLAN.md` — the 8 phases, files changed, blockers.
- `docs/ZERO_COST_AUDIT.md` — full $0 dependency/service ledger.
- `SIDESTORE_TROUBLESHOOTING.md` — install/refresh troubleshooting (free Apple Account only).
