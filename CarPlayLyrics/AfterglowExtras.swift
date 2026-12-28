import SwiftUI
import UIKit

// AFTERGLOW v2 extras: word karaoke, driving mode, onboarding.
// All free/on-device. No fake controls: every button maps to a real action.

/// Current line with word-by-word highlighting when enhanced LRC timing
/// exists; otherwise the whole line, exactly as before.
struct KaraokeLine: View {
    @ObservedObject var manager: NowPlayingManager
    var fontSize: CGFloat = 32

    var body: some View {
        Group {
            if manager.currentWords.isEmpty {
                Text(manager.currentLine)
                    .font(.system(size: fontSize, weight: .bold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.65)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: manager.currentLine)
            } else {
                // AttributedString keeps wrapping natural while each word
                // lights up as it is sung.
                Text(attributedWords)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.65)
                    .animation(.easeInOut(duration: 0.15), value: manager.activeWordIndex)
            }
        }
        .accessibilityLabel(manager.currentLine)
    }

    private var attributedWords: AttributedString {
        var result = AttributedString()
        for (index, word) in manager.currentWords.enumerated() {
            var piece = AttributedString(word.text)
            piece.font = .system(size: fontSize, weight: .bold, design: .rounded)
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
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manager.currentTrack)
                            .font(.headline)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                        Text(manager.currentArtist)
                            .font(.subheadline)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    StatusDot(manager: manager)
                }

                Spacer()

                KaraokeLine(manager: manager, fontSize: 46)

                Capsule()
                    .fill(AppColors.sunsetGradient)
                    .frame(width: 56, height: 5)

                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                if manager.lyricState == .plain {
                    Text("Plain lyrics · not timed")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textMuted)
                }

                Spacer()

                if manager.progress >= 0 {
                    ProgressView(value: manager.progress)
                        .tint(AppColors.accent)
                }
                Text("Tap anywhere to exit")
                    .font(.caption)
                    .foregroundStyle(AppColors.textMuted)
            }
            .padding(28)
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
            title: "Keep it alive with SideStore",
            body: "Free SideStore installs expire after 7 days. Refresh AFTERGLOW and SideStore itself in SideStore before they expire, on Wi-Fi with LocalDevVPN connected."
        ),
    ]

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)
            VStack(spacing: 28) {
                Spacer()
                Image(systemName: steps[page].icon)
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(AppColors.accent)
                Text(steps[page].title)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                Text(steps[page].body)
                    .font(.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()

                HStack(spacing: 8) {
                    ForEach(steps.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? AppColors.accent : Color.white.opacity(0.25))
                            .frame(width: index == page ? 26 : 8, height: 8)
                    }
                }

                Button {
                    haptic()
                    if page < steps.count - 1 {
                        withAnimation { page += 1 }
                    } else {
                        manager.hasCompletedOnboarding = true
                        dismiss()
                    }
                } label: {
                    Text(page < steps.count - 1 ? "Continue" : "Start Using AFTERGLOW")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity)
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
                }
            }
            .padding(28)
        }
        .interactiveDismissDisabled(false)
    }
}
