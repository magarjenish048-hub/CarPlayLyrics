import SwiftUI

// MARK: - AFTERGLOW Design System
// Warm artwork-driven redesign: OLED black, sunset amber, deep teal.
// This file is also compiled into the widget extension (see project.yml),
// so it must stay SwiftUI-only with no app-only dependencies.
// All previous token names are preserved so existing views keep compiling.

enum AppColors {
    static let canvas = Color.black
    static let surface = Color.white.opacity(0.07)
    static let surfaceStrong = Color.white.opacity(0.12)
    static let surfaceBorder = Color.white.opacity(0.14)

    /// Sunset amber — primary accent (buttons, live state, highlights).
    static let accent = Color(hex: 0xF6A821)
    static let accentSoft = Color(hex: 0xF6A821).opacity(0.16)
    /// Deep teal — secondary tint used in gradients / ambient washes.
    static let accentSecondary = Color(hex: 0x0E7490)
    static let accentSecondarySoft = Color(hex: 0x155E75).opacity(0.35)
    static let live = Color(hex: 0x34D399)

    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.68)
    static let textMuted = Color.white.opacity(0.42)

    static let statusPaused = Color(hex: 0xF59E0B)
    static let statusError = Color(hex: 0xF87171)
    /// Amber "proceed with care" — used for the "Approx match" badge.
    static let statusWarning = Color(hex: 0xFBBF24)
    static let container = Color(hex: 0x0B0D10).opacity(0.96)

    /// Warm sunset gradient for hero accents and the primary button glow.
    static var sunsetGradient: LinearGradient {
        LinearGradient(
            colors: [Color(hex: 0xFBBF24), Color(hex: 0xF97316)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    /// Teal-to-amber wash used behind artwork when no art is available.
    static var ambientGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(hex: 0x083344),
                Color(hex: 0x0B0D10),
                Color(hex: 0x431407).opacity(0.85)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

enum AppFonts {
    // CarPlay / Live Activity / widget.
    // carplayActive = the Live Activity lyric base size; spec 2 asks for
    // 17-19pt there (it was 20 and truncated long lines with an ellipsis
    // — now paired with minimumScaleFactor in the Live Activity view).
    static let carplayActive = Font.system(size: 18, weight: .bold, design: .rounded)
    static let carplayNext = Font.system(size: 13, weight: .medium, design: .rounded)
    // iPhone companion
    static let companionActive = Font.system(size: 30, weight: .bold, design: .rounded)
    static let companionNext = Font.system(size: 17, weight: .medium, design: .rounded)
    // Shared
    static let trackTitle = Font.system(size: 22, weight: .bold, design: .rounded)
    static let status = Font.subheadline
    static let timestamp = Font.caption.monospacedDigit()
    static let eyebrow = Font.system(size: 11, weight: .bold, design: .rounded)
}

enum AppMetrics {
    static let cardRadius: CGFloat = 24
    static let pillRadius: CGFloat = 14
    static let cardPadding: CGFloat = 18
    static let screenPadding: CGFloat = 20
    static let sectionSpacing: CGFloat = 18
    static let hairline: CGFloat = 0.75
    /// Clearance below scroll content so the floating tab bar
    /// (height + bottom margin) never covers the last row.
    static let tabBarClearance: CGFloat = 132

    // MARK: - Shared layout logic (views AND unit tests use these)

    /// Content column width inside the 20pt margins (spec 6.1): everything
    /// wraps inside this and never past the viewport edges. `max(280, …)`
    /// matches the historical behaviour at the smallest supported width
    /// (320pt -> 280pt column, exactly viewport - 40).
    static func contentWidth(for viewport: CGFloat) -> CGFloat {
        max(280, viewport - 2 * screenPadding)
    }

    /// Artwork hero side for a viewport (spec 6.2): never wider than the
    /// content column — so leading/trailing margins stay equal (hero is
    /// dead-centre) — capped at 320, shrinks on short screens so title,
    /// progress, lyric card and controls fit without crowding.
    static func heroSide(viewportWidth: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        min(320, viewportWidth - 2 * screenPadding, max(236, viewportHeight * 0.335))
    }

    /// Bottom padding for scroll content (spec 6.3): whatever a caller
    /// asks for, never below the 132pt tab-bar clearance.
    static func scrollBottomPadding(_ requested: CGFloat) -> CGFloat {
        max(requested, tabBarClearance)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }

    /// "#RRGGBB" string form — used for the artwork-derived ambient tint.
    init(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0
        guard s.count == 6, Scanner(string: s).scanHexInt64(&value) else {
            self = Color(hex: 0xF6A821)
            return
        }
        self = Color(hex: UInt32(value))
    }
}

// MARK: - User preferences (shared @AppStorage keys)

/// Single source of truth for preference keys, so Settings, the lyrics
/// tab, and the extras all read/write the same values.
enum AfterglowPrefs {
    static let accent = "afterglow.accent"
    static let lyricScale = "afterglow.lyricScale"
    static let bgIntensity = "afterglow.bgIntensity"
    static let bgBlur = "afterglow.bgBlur"
    static let animations = "afterglow.animations"
}

/// User-selectable accent. Raw value is what @AppStorage persists.
enum AfterglowAccent: String, CaseIterable, Identifiable {
    case amber
    case teal
    case rose
    case violet

    var id: String { rawValue }

    var label: String {
        switch self {
        case .amber: return "Amber"
        case .teal: return "Teal"
        case .rose: return "Rose"
        case .violet: return "Violet"
        }
    }

    var color: Color {
        switch self {
        case .amber: return Color(hex: 0xF6A821)
        case .teal: return Color(hex: 0x2DD4BF)
        case .rose: return Color(hex: 0xFB7185)
        case .violet: return Color(hex: 0xA78BFA)
        }
    }

    /// Tinted fill for chips / icon wells behind `color`.
    var soft: Color { color.opacity(0.16) }

    var gradient: LinearGradient {
        let end: Color
        switch self {
        case .amber: end = Color(hex: 0xF97316)
        case .teal: end = Color(hex: 0x0E7490)
        case .rose: end = Color(hex: 0xE11D48)
        case .violet: end = Color(hex: 0x7C3AED)
        }
        return LinearGradient(
            colors: [color, end],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Overflow-proof layout helpers
//
// The v2 lyrics tab clipped long romanized lines on both sides: text was
// sizing to its ideal (unwrapped) width and pushing past the screen.
// These modifiers pin content to the width it is offered and let it wrap
// vertically instead of overflowing horizontally.

extension View {
    /// For lyric / headline text: full offered width, wraps, never clips
    /// sideways. Pair with `lineLimit` + `minimumScaleFactor` on the Text.
    func afterglowWrapped(alignment: TextAlignment = .center) -> some View {
        self
            .multilineTextAlignment(alignment)
            .allowsTightening(true)
            .frame(maxWidth: .infinity, alignment: alignment.afterglowFrameAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
    }

    /// For cards / rows / stacks: never wider than the offered width.
    /// NOTE: leading-aligned — do NOT apply to width-capped content
    /// (e.g. the artwork hero) or it will hug the left margin.
    func afterglowConstrained() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// For width-capped content that must sit dead-centre in the
    /// column (artwork hero, title block, progress, controls).
    func afterglowCentered() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension TextAlignment {
    var afterglowFrameAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .trailing: return .trailing
        case .center: return .center
        }
    }
}

// MARK: - Concept C tokens (kept name-compatible, retuned to the mockup)

enum ConceptC {
    static let backgroundBlur: CGFloat = 72
    static let backgroundDim: Double = 0.55
    static let artworkRadius: CGFloat = 28
    static let heroArtSize: CGFloat = 300
    static let ambientOpacity: Double = 0.34
    static let sectionGap: CGFloat = 20

    static let display = Font.system(size: 34, weight: .bold, design: .rounded)
    static let displayNext = Font.system(size: 19, weight: .medium, design: .rounded)
    static let screenTitle = Font.system(size: 34, weight: .bold, design: .rounded)
    static let rowTitle = Font.system(size: 16, weight: .semibold, design: .rounded)
}

// MARK: - Reusable pieces

/// Animated equalizer bars for the live / playing state.
/// Bars dance while playing, sit still when paused, and stay static
/// under Reduce Motion.
struct EqualizerBars: View {
    var isPlaying: Bool
    var color: Color = AppColors.accent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isPlaying && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    bars(at: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(at: nil)
            }
        }
        .accessibilityHidden(true)
    }

    private func bars(at time: TimeInterval?) -> some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: barHeight(index: index, time: time))
            }
        }
        .frame(height: 18, alignment: .bottom)
    }

    private func barHeight(index: Int, time: TimeInterval?) -> CGFloat {
        guard let time else {
            // Paused / Reduce Motion resting heights.
            return [5, 9, 13, 8, 6][index]
        }
        let wave = sin(time * 6.0 + Double(index) * 1.15)
            + 0.45 * sin(time * 10.5 + Double(index) * 2.1)
        return CGFloat(min(17, max(3, 9.5 + 5.5 * wave)))
    }
}

/// Blurred colour orbs + fine grain over a dark backdrop, so an empty /
/// artwork-less screen reads as a designed aurora instead of a flat wash.
/// `intensity` is roughly 0...1 (values above 1 are clamped to 1.5).
struct AuroraOrbs: View {
    var base: Color
    var accent: Color
    var intensity: Double
    var animated: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0.35

    private var clampedIntensity: Double { min(max(intensity, 0), 1.5) }
    private var shouldAnimate: Bool { animated && !reduceMotion }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let span = max(width, height)

            ZStack {
                // Accent glow, top trailing, drifting slowly.
                orb(
                    color: accent,
                    size: span * 0.95,
                    x: width * (0.80 + 0.06 * phase),
                    y: height * (0.06 + 0.05 * phase),
                    opacity: 0.40
                )
                // Base glow, top leading, drifting the other way.
                orb(
                    color: base,
                    size: span * 0.90,
                    x: width * (0.14 - 0.04 * phase),
                    y: height * (0.16 - 0.04 * phase),
                    opacity: 0.38
                )
                // Accent echo low on the leading side.
                orb(
                    color: accent,
                    size: span * 0.70,
                    x: width * (0.08 + 0.05 * phase),
                    y: height * (0.86 - 0.05 * phase),
                    opacity: 0.24
                )
                // Base wash behind the lower centre (behind the tab bar).
                orb(
                    color: base,
                    size: span * 0.80,
                    x: width * (0.72 - 0.05 * phase),
                    y: height * (0.94 + 0.03 * phase),
                    opacity: 0.26
                )
                grain
            }
            .frame(width: width, height: height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { updateAnimation() }
        .onChange(of: animated) { _, _ in updateAnimation() }
        .onChange(of: reduceMotion) { _, _ in updateAnimation() }
    }

    private func orb(color: Color, size: CGFloat, x: CGFloat, y: CGFloat, opacity: Double) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        color.opacity(opacity * clampedIntensity),
                        color.opacity(opacity * 0.35 * clampedIntensity),
                        .clear
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .blur(radius: 42)
            .blendMode(.screen)
            .position(x: x, y: y)
    }

    /// Deterministic speckle so the grain is stable between renders
    /// (no flicker, no per-frame randomness).
    private var grain: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0, clampedIntensity > 0 else { return }
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func nextUnit() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double((seed >> 33) % 10_000) / 10_000.0
            }
            let dotColor = Color.white.opacity(0.055 * clampedIntensity)
            for _ in 0..<160 {
                let x = nextUnit() * size.width
                let y = nextUnit() * size.height
                let radius = 0.5 + nextUnit() * 0.9
                context.fill(
                    Path(ellipseIn: CGRect(x: x, y: y, width: radius, height: radius)),
                    with: .color(dotColor)
                )
            }
        }
    }

    private func updateAnimation() {
        if shouldAnimate {
            // Animate from the current phase so toggling never jumps.
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                phase = 1
            }
        } else {
            withAnimation(.easeInOut(duration: 0.3)) {
                phase = 0.35
            }
        }
    }
}

/// Warm ambient backdrop used when no artwork is available yet.
/// Static orbs here: this view is also used in widget / Live Activity
/// contexts where a repeating animation would never run.
struct AmbientGlow: View {
    var body: some View {
        ZStack {
            AppColors.ambientGradient
            AuroraOrbs(
                base: AppColors.accentSecondary,
                accent: AppColors.accent,
                intensity: 0.85,
                animated: false
            )
        }
        .allowsHitTesting(false)
    }
}

/// Soft glass card: translucent fill, hairline border, top highlight.
/// Content is pinned to the offered width so a long line inside a card
/// wraps instead of pushing the card past the screen edge.
struct GlassCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }
    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(AppMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous)
                    .fill(AppColors.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: AppMetrics.hairline
                            )
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous))
    }
}

/// Small caps section label, e.g. "RECENTLY PLAYED".
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(AppFonts.eyebrow)
            .tracking(1.4)
            .foregroundStyle(AppColors.textMuted)
            .lineLimit(1)
            .truncationMode(.tail)
            .allowsTightening(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Icon in a tinted rounded square, used at the head of settings cards.
struct CardIcon: View {
    let systemName: String
    var tint: Color = AppColors.accent
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
