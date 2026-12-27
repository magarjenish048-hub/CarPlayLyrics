# AFTERGLOW — Implementation Plan

_Mapped to the 8 phases of `AFTERGLOW_ZERO_COST_OPENCODE.md` §"IMPLEMENTATION PROCESS". Status reflects the pass performed on 2026-12-27._

## Phase status

| # | Phase | Status | Notes |
|---|---|---|---|
| 1 | Fix defects, preserve working behavior | ✅ this pass | D1 display name, D5 behavior locked by tests, D9 documented (bundle ID kept on purpose) |
| 2 | Concept C design system + iPhone screens | ✅ this pass | New `ConceptC` tokens + 4-tab shell: Now Playing / Lyrics / Library / Settings; blurred artwork background, ambient tint, minimal controls |
| 3 | Stabilize music-provider integrations | ✅ preserved + extended | Apple Music path untouched; Spotify PKCE untouched; artwork added for both; source is always labeled in UI |
| 4 | Free/local lyrics architecture | ✅ this pass | Provider-independent: LRCLIB (network+cache) → user-imported `.lrc` (new) → explicit unavailable state. No scraping, no fabricated lyrics |
| 5 | Timestamp synchronization + tests | ✅ this pass | `LyricsSyncEngine` extracted as pure logic; `CarPlayLyricsTests` target; CI runs `xcodebuild test` on a simulator |
| 6 | iPhone widgets | ✅ already existed; extended | systemSmall/systemMedium widget + artwork thumbnail + "show upcoming line" user preference |
| 7 | CarPlay widget/Live Activity targets | ✅ already existed; preserved | Live Activity `.small` family + WidgetKit widget on the dashboard are Apple's supported paths (no special entitlement). **Untested on real CarPlay hardware — labeled BLOCKED (needs device)** |
| 8 | Regression tests + document blockers | ✅ this pass | CI = build + unit tests; blockers listed below |

## Files changed in this pass

| File | Change |
|---|---|
| `docs/PROJECT_AUDIT.md` | new — repository audit |
| `docs/IMPLEMENTATION_PLAN.md` | new — this file |
| `docs/ZERO_COST_AUDIT.md` | new — dependency/cost ledger |
| `CarPlayLyrics/LyricsSyncEngine.swift` | **new** — pure, tested sync resolver (active line, offset, sanitize, seek/pause-safe) |
| `CarPlayLyrics/LyricsService.swift` | + generation counter (cancels stale responses), + `save(lines:for:artist:)` for LRC import, cache decode helper |
| `CarPlayLyrics/NowPlayingManager.swift` | delegates line resolution to `LyricsSyncEngine`, raw playback position passed (offset applied once), + artwork pipeline (Apple Music / Spotify), + ambient tint, + `.lrc` import entry point, + stale-fetch guard |
| `CarPlayLyrics/CarPlayLyricsApp.swift` | Concept C rewrite: TabView (Now Playing, Lyrics, Library, Settings), blurred artwork background, ambient gradient, full-screen lyrics, library list with authorization states, settings (offset, Spotify, widget options, LRC import, cache clear, about) |
| `CarPlayLyrics/DesignSystem.swift` | + Concept C tokens (cinematic surfaces, artwork radii, type ramp) — Midnight Cockpit tokens kept (widget/Live Activity still use them) |
| `CarPlayLyricsWidget/LyricsWidget.swift` | + artwork thumbnail, + upcoming-line preference, Concept C near-black container |
| `project.yml` | + `CFBundleDisplayName: AFTERGLOW`, + `CarPlayLyricsTests` target, + scheme test config |
| `CarPlayLyricsTests/LyricsSyncTests.swift` | **new** — parsing, matching, pause/resume, seeking, track changes, offsets, stale data |
| `.github/workflows/build-ipa.yml` | + unit-test step (simulator) before archive |
| `README.md` | rebrand + new feature documentation |

## Verification commands & results (this environment)

| Command | Environment | Result |
|---|---|---|
| `git push origin main` | Windows (PowerShell) | success |
| GitHub Actions `Build CarPlayLyrics IPA` (build **and** `xcodebuild test`) | macOS runner | see CI status reported in session — claimed green only if the run is actually green |
| HTML previews (app, CarPlay, widget, Concept C) | Windows browser | rendered and shown to user |
| Device install / CarPlay hardware behavior | — | **NOT tested — requires physical iPhone/CarPlay (BLOCKED)** |

## Known blockers / not completable from Windows

1. **Physical device & CarPlay testing** — requires the user's iPhone (via SideStore) and a car head unit. All CarPlay claims here are code-reviewed + CI-built, not hardware-tested.
2. **Exact Spotify synchronization** — the free Spotify Web API exposes `progress_ms` only on poll; true sample-accurate sync is technically impossible without paid/unsupported APIs. Implemented as labeled best-effort; the spec forbids faking this.
3. **LRCLIB terms for this exact use** — marked UNVERIFIED in `ZERO_COST_AUDIT.md`; the architecture keeps LRCLIB behind a provider interface so it can be disabled without touching the sync engine, and user-imported LRC is the guaranteed-free path.
4. **Free Apple ID limits** — 3 sideloaded apps, 7-day expiry (refresh via SideStore), ≤10 App IDs/7 days (reason bundle ID is unchanged).
