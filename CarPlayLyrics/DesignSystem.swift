import SwiftUI

// MARK: - Midnight Cockpit Design System (UI_SPEC.md §2)
// Single source of truth for colors, typography, spacing and radius.

enum AppColors {
    // Colors
    static let canvas = Color.black                                     // #000000 OLED
    static let surface = Color(hex: 0x12141A).opacity(0.85)             // cards & panels
    static let surfaceBorder = Color.white.opacity(0.10)                 // 0.75pt hairline
    static let accent = Color(hex: 0x22D3EE)                             // electric cyan
    static let accentSoft = Color(hex: 0x22D3EE).opacity(0.14)           // ambient glow / pills
    static let textPrimary = Color.white                                 // active lyric
    static let textSecondary = Color.white.opacity(0.62)                 // next line, artist
    static let textMuted = Color.white.opacity(0.38)                     // timestamps, empty states
    static let statusPaused = Color(hex: 0xF59E0B)                       // amber
    static let statusError = Color(hex: 0xEF4444)                        // soft red
    static let container = Color(hex: 0x08090C).opacity(0.95)            // Live Activity container
}

enum AppFonts {
    // CarPlay / Live Activity
    static let carplayActive = Font.system(size: 19, weight: .bold, design: .rounded)
    static let carplayNext = Font.system(size: 13, weight: .medium, design: .rounded)
    // iPhone companion
    static let companionActive = Font.system(size: 26, weight: .bold, design: .rounded)
    static let companionNext = Font.system(size: 16, weight: .medium, design: .rounded)
    // Shared
    static let trackTitle = Font.headline.weight(.semibold)
    static let status = Font.subheadline
    static let timestamp = Font.caption.monospacedDigit()
}

enum AppMetrics {
    static let cardRadius: CGFloat = 22
    static let pillRadius: CGFloat = 14
    static let cardPadding: CGFloat = 18
    static let sectionSpacing: CGFloat = 16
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
}

// MARK: - Reusable pieces

/// Soft radial cyan glow used behind the hero lyric card.
struct AmbientGlow: View {
    var body: some View {
        RadialGradient(
            colors: [AppColors.accentSoft, .clear],
            center: .center,
            startRadius: 0,
            endRadius: 220
        )
        .blur(radius: 30)
        .allowsHitTesting(false)
    }
}

/// Glassy OLED card surface used across the companion UI.
struct GlassCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }
    var body: some View {
        content
            .padding(AppMetrics.cardPadding)
            .frame(maxWidth: .infinity)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous)
                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )
    }
}
