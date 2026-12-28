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
    // CarPlay / Live Activity / widget
    static let carplayActive = Font.system(size: 20, weight: .bold, design: .rounded)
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
    static let screenPadding: CGFloat = 22
    static let sectionSpacing: CGFloat = 18
    static let hairline: CGFloat = 0.75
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

/// Warm ambient backdrop used when no artwork is available yet.
struct AmbientGlow: View {
    var body: some View {
        ZStack {
            AppColors.ambientGradient
            RadialGradient(
                colors: [AppColors.accent.opacity(0.28), .clear],
                center: UnitPoint(x: 0.5, y: 0.32),
                startRadius: 0,
                endRadius: 320
            )
            RadialGradient(
                colors: [AppColors.accentSecondary.opacity(0.35), .clear],
                center: UnitPoint(x: 0.15, y: 0.05),
                startRadius: 0,
                endRadius: 300
            )
        }
        .allowsHitTesting(false)
    }
}

/// Soft glass card: translucent fill, hairline border, top highlight.
struct GlassCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }
    var body: some View {
        content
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
