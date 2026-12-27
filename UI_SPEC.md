# CarPlayLyrics — Aesthetic UI & Design Specification (`UI_SPEC.md`)

## 1. Visual Direction: "Midnight Cockpit" (Minimalist Aesthetic OLED)
- **Mood:** Sleek, calm, automotive luxury (inspired by Apple Music Sing + modern EV dashboards).
- **Goal:** High-contrast aesthetic beauty on an **iPhone 15** and **wireless CarPlay** display without distracting clutter while driving.
- **Core Principles:**
  - **OLED-first depth:** True black (`#000000`) and deep charcoal (`#0C0E12`) backgrounds with subtle translucent glass surfaces.
  - **Ambient tinting (subtle):** Use a very soft, low-opacity radial glow behind the active lyric card (never noisy album art directly behind text).
  - **Breathing room:** Generous padding, rounded continuous corners (`.continuous`), crisp hairline borders (`white.opacity(0.08)`).
  - **Single-glance clarity:** Zero scrolling walls of text on CarPlay; max 2 lines active lyric + 1 line preview.

## 2. Design Tokens (Create `CarPlayLyrics/DesignSystem.swift`)
### Colors
- `AppColors.canvas`: `#000000` (pure OLED black)
- `AppColors.surface`: `#12141A` at `0.85` opacity (cards & panels)
- `AppColors.surfaceBorder`: `Color.white.opacity(0.10)` (`0.75pt` hairline)
- `AppColors.accent`: `#22D3EE` (electric cyan — active playback, progress, focus ring)
- `AppColors.accentSoft`: `#22D3EE` at `0.14` opacity (soft ambient glow / pill backgrounds)
- `AppColors.textPrimary`: `#FFFFFF` (active lyric line)
- `AppColors.textSecondary`: `Color.white.opacity(0.62)` (next lyric preview, artist)
- `AppColors.textMuted`: `Color.white.opacity(0.38)` (timestamps, metadata, empty states)
- `AppColors.statusPaused`: `#F59E0B` (amber — paused indicator)
- `AppColors.statusError`: `#EF4444` (soft red — lyric lookup error)

### Typography
- **CarPlay / Live Activity Active Lyric:** `.system(size: 19, weight: .bold, design: .rounded)` — `lineLimit(2)`, tight leading.
- **CarPlay / Live Activity Next Lyric:** `.system(size: 13, weight: .medium, design: .rounded)` — `lineLimit(1)`, ellipsis truncation.
- **iPhone Companion Active Lyric:** `.system(size: 26, weight: .bold, design: .rounded)` — centered, animated crossfade.
- **iPhone Companion Next Lyric:** `.system(size: 16, weight: .medium, design: .rounded)` — muted.
- **Track Title:** `.headline.weight(.semibold)`
- **Artist / Status:** `.subheadline`, secondary.
- **Timestamps / Offset Readout:** `.caption.monospacedDigit()` (prevents layout jitter).

### Spacing & Radius
- Card corner radius: `22pt` (`RoundedRectangle(cornerRadius: 22, style: .continuous)`)
- Pill / button radius: `14pt` or `Capsule()`
- Standard card padding: `18pt`
- Section spacing: `16pt`

## 3. Component Specifications

### A. CarPlay Live Activity (`LyricsLiveActivity.swift`)
- **Container:** Deep obsidian (`#08090C` at `0.95` opacity) with a `0.75pt` subtle white border (`0.08` opacity).
- **Header Row:** Tiny pulsing/static dot + track title (truncated at 1 line) on the left; playback icon (`music.note` in cyan when playing, `pause.fill` in amber when paused) on the right.
- **Hero Lyric:** Bold white rounded font, max 2 lines, left-aligned for fast eye tracking.
- **Next Line Preview:** Single muted line below active lyric (hidden if empty/instrumental).
- **Dynamic Island:**
  - `compactLeading`: Cyan music note icon (or amber pause icon).
  - `compactTrailing`: Single-line truncated active lyric (`maxWidth: 84`, fades cleanly).
  - `expandedCenter`: Track header + bold current line + muted next line.
  - `minimal`: Cyan music note icon.

### B. iPhone 15 Companion App (`CarPlayLyricsApp.swift`)
- **Layout Structure (Top to Bottom):**
  1. **Ambient Header:** Status pill (`● Live on CarPlay` / `● Ready` / `● Paused`) + subtle audio source badge (`Apple Music` / `Manual`).
  2. **Hero Lyric Preview Card:** Large glassmorphic OLED card with subtle cyan ambient glow behind it, showing Track + Artist, animated **Current Lyric**, and dimmed **Next Lyric**.
  3. **Primary Action Bar:** Prominent full-width capsule button (`Start CarPlay Sync` / `Stop Sync`) with haptic feedback (`UIImpactFeedbackGenerator(style: .medium)`).
  4. **Sync Offset Control:** Sleek inline slider (`-2.0s` to `+2.0s`, step `0.1s`) with monospaced readout (`+0.0s`) and quick reset button.
  5. **Collapsible Manual Track Lookup:** Clean card/sheet for testing Spotify or any song (`Song Title`, `Artist Name`, `Fetch & Push`).

## 4. Required UI States
OpenCode must implement clean, intentional visuals for every state:
- **Playing:** Cyan accent glow, animated lyric transition (`.contentTransition(.opacity)` or smooth easeInOut `0.22s`).
- **Paused:** Amber status badge, slightly dimmed lyric card (`0.75` opacity).
- **Loading Lyrics:** Subtle shimmer/progress indicator inside the hero card (`Fetching synced lyrics...`).
- **Instrumental / No Lyrics Found:** Minimalist music note icon + `"♪ Instrumental / No synced lyrics"` (never blank space).
- **Error / Offline:** Soft red status chip + concise message + `"Retry"` action button.

## 5. Animation & Micro-Interactions
- **Lyric Line Change:** Smooth `withAnimation(.easeInOut(duration: 0.25))` crossfade + subtle `4pt` vertical slide.
- **Sync Toggle:** Haptic feedback + smooth icon/label morph.
- **Zero Distraction:** No flashing lights, no rapid rainbow gradients, no spinning album art on CarPlay.

## 6. Verification Checklist for OpenCode
- [ ] Extract all colors, fonts, and spacing into `CarPlayLyrics/DesignSystem.swift`.
- [ ] Refactor `CarPlayLyricsApp.swift` and `LyricsLiveActivity.swift` to use `DesignSystem`.
- [ ] Add `-2.0s` to `+2.0s` offset slider to `NowPlayingManager.swift` and wire it into the timestamp calculation.
- [ ] Test truncation rules with very long track titles, long lyric lines, and non-ASCII text.
- [ ] Ensure everything compiles cleanly with `xcodegen` and `.github/workflows/build-ipa.yml` on `macos-latest`.
