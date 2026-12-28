import SwiftUI
import UIKit

// AFTERGLOW extras: word karaoke, lyric controls, driving mode, onboarding.
// All free/on-device. No fake controls: every button maps to a real action.
// Every text-bearing view here is width-constrained so long romanized
// lines wrap inside the screen instead of clipping on both sides.

/// Current line with word-by-word highlighting when enhanced LRC timing
/// exists; otherwise the whole line, exactly as before.
/// Font size honours the user's lyric-scale preference, and the line is
/// hard-constrained to the offered width (wrap + shrink, never overflow).
struct KaraokeLine: View {
    @ObservedObject var manager: NowPlayingManager
    var fontSize: CGFloat = 32

    @AppStorage(AfterglowPrefs.lyricScale) private var lyricScale: Double = 1.0
    @AppStorage(AfterglowPrefs.animations) private var animationsEnabled: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveFontSize: CGFloat {
        fontSize * CGFloat(min(max(lyricScale, 0.8), 1.35))
    }

    private var motionEnabled: Bool { animationsEnabled && !reduceMotion }

    var body: some View {
        ZStack {
            lineView
                .id(manager.currentLine)
                .transition(lineTransition)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
        .animation(
            motionEnabled ? .spring(response: 0.42, dampingFraction: 0.86) : nil,
            value: manager.currentLine
        )
        .accessibilityLabel(manager.currentLine)
    }

    @ViewBuilder
    private var lineView: some View {
        if manager.currentWords.isEmpty {
            Text(manager.currentLine)
                .font(.system(size: effectiveFontSize, weight: .bold, design: .rounded))
                .foregroundStyle(AppColors.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.55)
                .allowsTightening(true)
                .frame(maxWidth: .infinity, alignment: .center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        } else {
            // AttributedString keeps wrapping natural while each word
            // lights up as it is sung.
            Text(attributedWords)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.55)
                .allowsTightening(true)
                .frame(maxWidth: .infinity, alignment: .center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .animation(
                    motionEnabled ? .easeInOut(duration: 0.15) : nil,
                    value: manager.activeWordIndex
                )
        }
    }

    /// New line rises in (slide + fade + slight scale); old line leaves
    /// upward. Identity when animations are off or Reduce Motion is on.
    private var lineTransition: AnyTransition {
        guard motionEnabled else { return .identity }
        return .asymmetric(
            insertion: .move(edge: .bottom)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.96)),
            removal: .move(edge: .top)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.98))
        )
    }

    private var attributedWords: AttributedString {
        var result = AttributedString()
        for (index, word) in manager.currentWords.enumerated() {
            var piece = AttributedString(word.text)
            piece.font = .system(size: effectiveFontSize, weight: .bold, design: .rounded)
            if let active = manager.activeWordIndex {
                piece.foregroundColor = index <= active
                    ? AppColors.textPrimary
                    : AppColors.textPrimary.opacity(0.38)
            } else {
                piece.foregroundColor = AppColors.textPrimary.opacity(0.55)
            }
            result += piece
            if index < manager.currentWords.count - 1 {
                result += AttributedString(" ")
            }
        }
        return result
    }
}

/// Glass pill row under the lyric: favourite, driving mode, lyric size,
/// copy, share. Icon-only and fully flexible, so all six controls fit a
/// 320pt-wide screen with room to spare.
struct LyricControlsRow: View {
    @ObservedObject var manager: NowPlayingManager

    @AppStorage(AfterglowPrefs.lyricScale) private var lyricScale: Double = 1.0
    @AppStorage(AfterglowPrefs.accent) private var accentRaw: String = AfterglowAccent.amber.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    private var accent: AfterglowAccent {
        AfterglowAccent(rawValue: accentRaw) ?? .amber
    }

    private var hasTrack: Bool { manager.currentTrack != "No Song Playing" }
    private var hasLyric: Bool {
        !manager.currentLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shareText: String {
        let line = manager.currentLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = manager.currentArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        let credit = artist.isEmpty
            ? manager.currentTrack
            : "\(manager.currentTrack) by \(artist)"
        return line.isEmpty ? credit : "\u{201C}\(line)\u{201D} — \(credit)"
    }

    var body: some View {
        HStack(spacing: 8) {
            pillButton(
                systemName: manager.isCurrentFavourite ? "heart.fill" : "heart",
                tint: manager.isCurrentFavourite ? accent.color : AppColors.textPrimary,
                label: manager.isCurrentFavourite ? "Remove from favourites" : "Add to favourites",
                isEnabled: hasTrack
            ) {
                manager.toggleFavourite()
            }

            pillButton(
                systemName: "car.fill",
                tint: AppColors.textPrimary,
                label: "Open driving mode",
                isEnabled: true
            ) {
                manager.drivingMode = true
            }

            sizeButton(isIncrease: false)
            sizeButton(isIncrease: true)

            pillButton(
                systemName: copied ? "checkmark" : "doc.on.doc",
                tint: copied ? AppColors.live : AppColors.textPrimary,
                label: copied ? "Lyric copied" : "Copy current lyric",
                isEnabled: hasLyric
            ) {
                copyLyric()
            }

            ShareLink(item: shareText) {
                pillLabel {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.textPrimary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!hasLyric)
            .opacity(hasLyric ? 1 : 0.45)
            .accessibilityLabel("Share current lyric")
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { copyResetTask?.cancel() }
    }

    // MARK: Pieces

    private func pillButton(
        systemName: String,
        tint: Color,
        label: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            haptic()
            action()
        } label: {
            pillLabel {
                Image(systemName: systemName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(label)
    }

    private func sizeButton(isIncrease: Bool) -> some View {
        let atLimit = isIncrease ? lyricScale >= 1.35 - 0.001 : lyricScale <= 0.8 + 0.001
        return Button {
            haptic()
            let next = lyricScale + (isIncrease ? 0.1 : -0.1)
            // Round to one decimal so repeated taps land exactly on the
            // 0.8 / 1.35 clamps instead of drifting past them.
            lyricScale = min(1.35, max(0.8, (next * 10).rounded() / 10))
        } label: {
            pillLabel {
                Text(isIncrease ? "A+" : "A−")
                    .font(.system(size: isIncrease ? 17 : 14, weight: .bold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(.plain)
        .disabled(atLimit)
        .opacity(atLimit ? 0.45 : 1)
        .accessibilityLabel(isIncrease ? "Increase lyric size" : "Decrease lyric size")
        .accessibilityValue("\(Int((lyricScale * 100).rounded())) percent")
    }

    /// One flexible glass pill: grows/shrinks with the row, fixed height.
    private func pillLabel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(AppColors.surface, in: Capsule())
            .overlay(
                Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )
            .contentShape(Capsule())
    }

    private func copyLyric() {
        UIPasteboard.general.string = shareText
        copyResetTask?.cancel()
        if reduceMotion {
            copied = true
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { copied = true }
        }
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                copied = false
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { copied = false }
            }
        }
    }
}

/// Driving mode: one huge lyric, next line, progress, tap to exit.
/// No scrolling, no small targets. Auto-dims after 20 seconds; a tap
/// exits, so it should be opened before driving, not while moving.
struct DrivingModeView: View {
    @ObservedObject var manager: NowPlayingManager
    @Environment(\.dismiss) private var dismiss
    @State private var dimmed = false

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)
            Color.black.opacity(dimmed ? 0.55 : 0.15)
                .ignoresSafeArea()

            VStack(spacing: 26) {
                HStack(spacing: 10) {
                    if let data = manager.artworkData, let img = UIImage(data: data) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manager.currentTrack)
                            .font(.headline)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .allowsTightening(true)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(manager.currentArtist)
                            .font(.subheadline)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .allowsTightening(true)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    StatusDot(manager: manager)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                KaraokeLine(manager: manager, fontSize: 46)

                Capsule()
                    .fill(AppColors.sunsetGradient)
                    .frame(width: 56, height: 5)

                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.6)
                        .afterglowWrapped(alignment: .center)
                }
                if manager.lyricState == .plain {
                    Text("Plain lyrics · not timed")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textMuted)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .afterglowWrapped(alignment: .center)
                }

                Spacer(minLength: 0)

                if manager.progress >= 0 {
                    ProgressView(value: manager.progress)
                        .tint(AppColors.accent)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Tap anywhere to exit")
                    .font(.caption)
                    .foregroundStyle(AppColors.textMuted)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .afterglowWrapped(alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task {
            // Auto-dim; cancelled automatically when the view goes away.
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            withAnimation(.easeInOut(duration: 1.2)) { dimmed = true }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

/// First-run setup. Honest about the free CarPlay limit from the start.
struct OnboardingView: View {
    @ObservedObject var manager: NowPlayingManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AfterglowPrefs.animations) private var animationsEnabled: Bool = true
    @State private var page = 0

    private struct Step {
        let icon: String
        let title: String
        let body: String
    }

    private let steps: [Step] = [
        Step(
            icon: "music.note",
            title: "Lyrics that follow the song",
            body: "Play music in Apple Music or Spotify, tap Start Sync, and AFTERGLOW shows the current line, the next line, and word-by-word highlighting when the lyrics include word timing."
        ),
        Step(
            icon: "car.fill",
            title: "In the car, honestly",
            body: "This free build shows lyrics through the Live Activity and dashboard widget in CarPlay. A full-screen custom CarPlay app needs Apple's paid developer program and entitlement, so this app does not pretend otherwise. Driving Mode gives you a huge lyric on the phone instead."
        ),
        Step(
            icon: "metronome",
            title: "Fix sync once per song",
            body: "If a song feels early or late, nudge Sync Offset. AFTERGLOW remembers it for that song and reapplies it automatically next time."
        ),
        Step(
            icon: "arrow.triangle.2.circlepath",
            title: "Refreshing a free build",
            body: "Free personal builds expire after 7 days. Refresh or reinstall AFTERGLOW before it expires so it keeps opening, and keep whatever you use to sign it on the same Wi-Fi when you do."
        ),
    ]

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)
            VStack(spacing: 28) {
                Spacer(minLength: 0)

                VStack(spacing: 20) {
                    Image(systemName: steps[page].icon)
                        .font(.system(size: 54, weight: .light))
                        .foregroundStyle(AppColors.accent)
                        .fixedSize()
                    Text(steps[page].title)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .afterglowWrapped(alignment: .center)
                    Text(steps[page].body)
                        .font(.body)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(8)
                        .minimumScaleFactor(0.85)
                        .afterglowWrapped(alignment: .center)
                }
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .id(page)
                .transition(stepTransition)
                .animation(
                    animationsEnabled && !reduceMotion
                        ? .easeInOut(duration: 0.3)
                        : nil,
                    value: page
                )

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    ForEach(steps.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? AppColors.accent : Color.white.opacity(0.25))
                            .frame(width: index == page ? 26 : 8, height: 8)
                    }
                }
                .fixedSize()

                Button {
                    haptic()
                    if page < steps.count - 1 {
                        if animationsEnabled && !reduceMotion {
                            withAnimation(.easeInOut(duration: 0.3)) { page += 1 }
                        } else {
                            page += 1
                        }
                    } else {
                        manager.hasCompletedOnboarding = true
                        dismiss()
                    }
                } label: {
                    Text(page < steps.count - 1 ? "Continue" : "Start Using AFTERGLOW")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.black)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .allowsTightening(true)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 16)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)

                if page < steps.count - 1 {
                    Button("Skip") {
                        manager.hasCompletedOnboarding = true
                        dismiss()
                    }
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
        }
        .interactiveDismissDisabled(false)
    }

    private var stepTransition: AnyTransition {
        guard animationsEnabled && !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }
}
