import ActivityKit
import WidgetKit
import SwiftUI

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsActivityAttributes.self) { context in
            // MARK: CarPlay / lock-screen presentation
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(context.state.isPlaying ? AppColors.accent : AppColors.statusPaused)
                        .frame(width: 6, height: 6)
                    Text(context.attributes.trackTitle)
                        .font(AppFonts.carplayNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Image(systemName: context.state.isPlaying ? "music.note" : "pause.fill")
                        .font(.caption)
                        .foregroundStyle(context.state.isPlaying ? AppColors.accent : AppColors.statusPaused)
                }

                Text(context.state.currentLine)
                    .font(AppFonts.carplayActive)
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(2)
                    .lineSpacing(-1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.container)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: AppMetrics.hairline)
            )
            .activityBackgroundTint(.clear)
            .activitySystemActionForegroundColor(AppColors.accent)

        } dynamicIsland: { context in
            DynamicIsland {
                // Expanded: track header + hero line + muted next line
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(context.state.isPlaying ? AppColors.accent : AppColors.statusPaused)
                                .frame(width: 5, height: 5)
                            Text("\(context.attributes.trackTitle) · \(context.attributes.artistName)")
                                .font(AppFonts.carplayNext)
                                .foregroundStyle(AppColors.textMuted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Image(systemName: context.state.isPlaying ? "music.note" : "pause.fill")
                                .font(.caption2)
                                .foregroundStyle(context.state.isPlaying ? AppColors.accent : AppColors.statusPaused)
                        }
                        Text(context.state.currentLine)
                            .font(AppFonts.carplayActive)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(2)
                            .lineSpacing(-1)
                            .multilineTextAlignment(.leading)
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
                    .frame(maxWidth: 84, alignment: .trailing)
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(AppColors.accent)
            }
        }
        // Spec §9.1: opt into the CarPlay/small presentation family
        .supplementalActivityFamilies([.small])
    }
}
