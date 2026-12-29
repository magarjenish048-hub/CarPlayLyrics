import ActivityKit
import WidgetKit
import SwiftUI
import UIKit

// AFTERGLOW Live Activity — realistic free CarPlay presentation.
// This is a compact lyric card (lock screen / CarPlay dashboard /
// Dynamic Island), not a full-screen custom CarPlay app. Apple does not
// allow that without a paid developer account + CarPlay entitlement,
// and even then only with Apple's templates.
// API preserved: LyricsActivityAttributes with trackTitle/artistName and
// state currentLine/nextLine/isPlaying.
//
// HONEST LIMIT (spec 3): ActivityKit cannot schedule future local
// updates and there is no free push/server, so this card CANNOT update
// while the iPhone is locked — Verse updates it only while the app is
// awake (line change / play-pause). For locked-phone lyrics use the
// widgets: "Verse Current" + "Verse Next" precompute their timelines
// and advance with the app suspended.

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivityAttributes.self) { context in
            // MARK: Lock screen / CarPlay dashboard card
            // Compact on purpose (spec 2): reduced padding/spacing so the
            // lyric owns the card; the current line is auto-fitted so a
            // long line scales down instead of ellipsizing.
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: "music.note")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppColors.accent)
                    Text("Lyrics")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Text("· \(context.attributes.trackTitle)")
                        .font(AppFonts.carplayNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Self.livePill(isPlaying: context.state.isPlaying)
                }

                HStack(alignment: .top, spacing: 12) {
                    if let data = UserDefaults(suiteName: "group.com.personal.carplaylyrics")?.data(forKey: "lyricsArtwork"),
                       let img = UIImage(data: data) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(context.state.currentLine)
                            .font(AppFonts.carplayActive)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(2)
                            .lineSpacing(-1)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(WidgetTextFit.currentMinScale)
                            .allowsTightening(true)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.25), value: context.state.currentLine)

                        if !context.state.nextLine.isEmpty {
                            Text(context.state.nextLine)
                                .font(AppFonts.carplayNext)
                                .foregroundStyle(AppColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentTransition(.opacity)
                                .animation(.easeInOut(duration: 0.25), value: context.state.nextLine)
                        }
                        if context.state.isPlainLyrics {
                            Text("Plain lyrics · not timed")
                                .font(.caption2)
                                .foregroundStyle(AppColors.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if context.state.progress >= 0 {
                    ProgressView(value: context.state.progress)
                        .tint(AppColors.accent)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [
                        Color(hex: 0x0C222B),
                        AppColors.container,
                        Color(hex: 0x2A1608)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: AppMetrics.hairline)
            )
            .activityBackgroundTint(.clear)
            .widgetURL(URL(string: "carplaylyrics://lyrics"))
            .activitySystemActionForegroundColor(AppColors.accent)

        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(AppColors.accent)
                            Text("\(context.attributes.trackTitle) · \(context.attributes.artistName)")
                                .font(AppFonts.carplayNext)
                                .foregroundStyle(AppColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Self.livePill(isPlaying: context.state.isPlaying)
                        }
                        Text(context.state.currentLine)
                            .font(AppFonts.carplayActive)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(2)
                            .lineSpacing(-1)
                            .multilineTextAlignment(.leading)
                            .minimumScaleFactor(WidgetTextFit.currentMinScale)
                            .allowsTightening(true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !context.state.nextLine.isEmpty {
                            Text(context.state.nextLine)
                                .font(AppFonts.carplayNext)
                                .foregroundStyle(AppColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "music.note" : "pause.fill")
                    .foregroundStyle(context.state.isPlaying ? AppColors.accent : AppColors.statusPaused)
            } compactTrailing: {
                Text(context.state.currentLine)
                    .font(AppFonts.carplayNext)
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: 84, alignment: .trailing)
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(AppColors.accent)
            }
        }
        .supplementalActivityFamilies([.small])
    }

    private static func livePill(isPlaying: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isPlaying ? AppColors.live : AppColors.statusPaused)
                .frame(width: 6, height: 6)
            Text(isPlaying ? "LIVE" : "PAUSED")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(isPlaying ? AppColors.live : AppColors.statusPaused)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            (isPlaying ? AppColors.live : AppColors.statusPaused).opacity(0.14),
            in: Capsule()
        )
    }
}
