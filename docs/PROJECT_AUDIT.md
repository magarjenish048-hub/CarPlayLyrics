# AFTERGLOW — Project Audit

_Audit performed on the existing CarPlayLyrics repository per `AFTERGLOW_ZERO_COST_OPENCODE.md` §"FIRST: INSPECT, DO NOT REWRITE". Nothing in this document changes code; it records what exists, what works, and why synchronization is imperfect._

## 1. Framework & architecture

| Aspect | Finding |
|---|---|
| Platform | Native iOS 26.0+, SwiftUI, target device iPhone 15 (family 1) |
| Language | Swift 5 (`SWIFT_VERSION: "5.0"` — language mode 5, not Swift 6 concurrency) |
| Build system | **XcodeGen** (`project.yml`) → generated `.xcodeproj` — no checked-in project file |
| CI | GitHub Actions, `macos-15` runner, newest Xcode auto-selected; unsigned archive → IPA artifact (SideStore re-signs on device) |
| Targets | `CarPlayLyrics` (app), `CarPlayLyricsWidget` (extension: Live Activity + WidgetKit widget) |
| Dependencies | **None.** No SPM packages, no CocoaPods, no third-party code |
| Frameworks used | SwiftUI, Foundation, MediaPlayer (`MPMusicPlayerController`), ActivityKit, WidgetKit, AuthenticationServices (Spotify PKCE), CryptoKit (PKCE S256), UIKit |
| Shared code | `LyricsModels.swift` + `DesignSystem.swift` compiled into **both** targets |
| Data sharing | App Group `group.com.personal.carplaylyrics` (UserDefaults snapshot for the widget) |
| Distribution | Personal sideload only: CI artifact → SideStore (free Apple ID) |

### Module map

```
CarPlayLyricsApp.swift    — @main App + ContentView (navigation, all screens, controls)
NowPlayingManager.swift   — @MainActor orchestrator: playback polling, lyric state,
                            Live Activity updates, widget snapshot pushes, offset,
                            scenePhase recovery, Spotify fallback
LyricsService.swift       — LRCLIB fetch + local disk cache (Caches/LyricsCache) + LRC parser
SpotifyService.swift      — OAuth 2.0 PKCE (ASWebAuthenticationSession), token refresh,
                            currently-playing polling (2 s throttle)
LyricsModels.swift        — LyricLine, LyricsActivityAttributes, LyricsWidgetSnapshot, TimedLine
DesignSystem.swift        — AppColors / AppFonts / AppMetrics tokens + AmbientGlow, GlassCard

CarPlayLyricsWidget/
  LyricsLiveActivity.swift — ActivityConfiguration: standard card + Dynamic Island layouts
  LyricsWidget.swift       — systemSmall/systemMedium widget, date-based self-ticking timeline
  CarPlayLyricsWidgetBundle.swift — @main WidgetBundle (Live Activity + widget)
```

## 2. What already works (must be preserved)

1. **Apple Music now-playing sync** — `MPMusicPlayerController.systemMusicPlayer` polled every 0.75 s; `currentPlaybackTime` is the real playback position (authoritative).
2. **LRCLIB lyrics** — fetch with local disk cache; LRC parsing; notFound/failed/instrumental/error states with Retry.
3. **Sync offset** (−2.0…+2.0 s, 0.1 steps) applied to line selection.
4. **scenePhase recovery** — timer restart + immediate re-sync on foreground.
5. **Spotify PKCE** — browser auth, no client secret, token refresh, currently-playing poll with local progress extrapolation between polls.
6. **Live Activity** — `.supplementalActivityFamilies([.small])`, standard + Dynamic Island layouts, 0.75 s updates while active.
7. **Widget** — App Group snapshot; one timeline entry per upcoming lyric change (zero reload-budget burn); three states (playing/paused/placeholder).
8. **CI** — green builds (8/8 steps) producing installable IPAs; releases published for Safari-side download.

## 3. Why synchronization is unreliable (root causes)

| # | Cause | Impact | Severity |
|---|---|---|---|
| S1 | **Tick interval is 0.75 s** — line changes can lag up to 0.75 s behind the true boundary | Perceptible late line flips | Medium (inherent to sampling; can't be zero without display-link per-frame updates) |
| S2 | **Spotify path has no position API** — Web API `progress_ms` polled every 2 s and extrapolated locally | Up to ~2 s drift + extrapolation error during pauses/seeks by other devices | High for Spotify; *not fixable for free* — documented limitation |
| S3 | **No seek/pause awareness beyond re-polling** — Apple Music pause is detected on next tick (≤0.75 s), seek same | Brief wrong-line windows after pause/seek | Low |
| S4 | **Offset applied at call sites** (`elapsed + offset` passed in two places) rather than inside one tested resolver — logic duplicated across manager/widget | Drift risk between surfaces if one site changes | Medium (fixed in this pass by extracting `LyricsSyncEngine`) |
| S5 | **Track-change invalidation is implicit** — depends on `lastLoadedKey` equality inside `tick()`; a stale fetch completing late can overwrite `lines` for a newer track (no cancellation token) | Old lyrics shown on new track until next fetch | Medium (fixed in this pass with generation counters) |
| S6 | **No unit tests** — parser, active-line selection, offset math, cache round-trip are all untested | Regressions invisible until device testing | High (fixed in this pass) |

**Honest statement for the audit:** with Apple Music, synchronization is *sampled*, not event-driven — it uses the real playback position (authoritative) sampled every 0.75 s, so worst-case line-flip latency is 0.75 s. With Spotify it is **best-effort extrapolation** and the app must never claim exact synchronization for that source (UI labels the source accordingly).

## 4. Defects & gaps found

- **D1** — No `CFBundleDisplayName`: home-screen icon reads "CarPlayLyrics".
- **D2** — No media-library authorization or Library screen; only now-playing metadata is used.
- **D3** — No local `.lrc` import path (required by the new spec's preferred lyrics fallback #1).
- **D4** — No unit-test target; nothing tests parsing/sync/cache.
- **D5** — `applyLines` keeps error strings through unrelated updates (intentional) but has no test proving it.
- **D6** — Album artwork is never fetched (blocks Concept C's blurred-artwork background).
- **D7** — Widget has no artwork and no user customization.
- **D8** — Manual track lookup lives only in the main view; no empty-state guidance.
- **D9** — Bundle ID `com.personal.carplaylyrics` and repo name remain "CarPlayLyrics" (kept deliberately: changing the App ID would consume one of the ≤10 App IDs available per 7 days on a free account and invalidate the installed app's provisioning — **brand carried by display name instead**).

## 5. Environment constraints (Windows-first)

- **No Xcode/macOS locally.** All Swift compilation and testing happens in GitHub Actions on macOS. Windows-side verification = PowerShell checks, YAML validation, HTML previews, and CI results.
- No Swift toolchain on Windows is assumed.
- Device/CarPlay hardware testing is impossible from this environment — every claim below is CI-verified unless labeled otherwise.

## 6. Audit verdict

The architecture is sound, dependency-free, and zero-cost. The work required by the new spec is **additive**: extract a tested sync engine, add local LRC import, add artwork + Concept C UI, add a Library/Settings structure — without touching the working polling, caching, PKCE, Live Activity, or widget-timeline designs.
