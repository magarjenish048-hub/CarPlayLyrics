import WidgetKit
import SwiftUI

// MARK: - Entry

struct LyricsWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: LyricsWidgetSnapshot?
    let currentLine: String
    let nextLine: String
    /// Line above the current one (Spotify-style dim/bold/dim stack).
    let prevLine: String
    let artwork: Data?

    static var preview: LyricsWidgetEntry {
        let snap = LyricsWidgetSnapshot(
            trackTitle: "Midnight City",
            artistName: "M83",
            currentLine: "Waiting on the city lights",
            nextLine: "to show me where the night ends",
            prevLine: "",
            isPlaying: true,
            playheadAtWrite: 6.0,
            writtenAt: .now,
            lines: [
                TimedLine(t: 0, s: "Waiting on the city lights"),
                TimedLine(t: 5.5, s: "to show me where the night ends"),
                TimedLine(t: 11, s: "Neon rivers running through me"),
            ]
        )
        return LyricsWidgetEntry(
            date: .now,
            snapshot: snap,
            currentLine: snap.currentLine,
            nextLine: snap.nextLine,
            prevLine: "",
            artwork: nil
        )
    }
}

// MARK: - Provider
//
// The app writes a snapshot (playhead + full lyric list) into the shared
// App Group defaults. This provider turns it into ONE timeline entry per
// upcoming lyric change, so the widget advances in step with the song
// with zero app involvement and zero reload-budget cost.

struct LyricsWidgetProvider: TimelineProvider {
    static let groupID = "group.com.personal.carplaylyrics"
    static let kind = "LyricsWidget"
    /// How far ahead entries are precomputed (covers a full song).
    private static let horizon: TimeInterval = 12 * 60

    func placeholder(in context: Context) -> LyricsWidgetEntry {
        .preview
    }

    func getSnapshot(in context: Context, completion: @escaping (LyricsWidgetEntry) -> Void) {
        completion(Self.entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LyricsWidgetEntry>) -> Void) {
        completion(Self.timeline(now: Date()))
    }

    // MARK: Loading

    private static func loadSnapshot() -> LyricsWidgetSnapshot? {
        guard let data = UserDefaults(suiteName: groupID)?.data(forKey: "lyricsSnapshot") else {
            return nil
        }
        return try? JSONDecoder().decode(LyricsWidgetSnapshot.self, from: data)
    }

    private static func loadArtwork() -> Data? {
        UserDefaults(suiteName: groupID)?.data(forKey: "lyricsArtwork")
    }

    /// Last line whose timestamp has passed at `effective` (-1 = before the first line).
    private static func lineIndex(effective: Double, lines: [TimedLine]) -> Int {
        var idx = -1
        for (i, line) in lines.enumerated() where line.t <= effective {
            idx = i
        }
        return idx
    }

    private static func entry(at date: Date, snapshot: LyricsWidgetSnapshot? = nil) -> LyricsWidgetEntry {
        let s = snapshot ?? loadSnapshot()
        guard let s else {
            return LyricsWidgetEntry(date: date, snapshot: nil, currentLine: "", nextLine: "", prevLine: "", artwork: nil)
        }
        // States without timed lines (instrumental, error, idle): render as-is.
        guard !s.lines.isEmpty else {
            return LyricsWidgetEntry(
                date: date, snapshot: s,
                currentLine: s.currentLine, nextLine: s.nextLine,
                prevLine: s.prevLine,
                artwork: loadArtwork()
            )
        }
        // Same math as NowPlayingManager.applyLines: effective = playhead + time since write.
        let effective = s.playheadAtWrite + date.timeIntervalSince(s.writtenAt)
        let idx = lineIndex(effective: effective, lines: s.lines)
        let current = idx >= 0 ? s.lines[idx].s : s.lines[0].s
        let next: String
        if idx >= 0 {
            next = (idx + 1 < s.lines.count) ? s.lines[idx + 1].s : ""
        } else {
            next = (s.lines.count > 1) ? s.lines[1].s : ""
        }
        let prev = (idx > 0) ? s.lines[idx - 1].s : ""
        return LyricsWidgetEntry(date: date, snapshot: s, currentLine: current, nextLine: next, prevLine: prev, artwork: loadArtwork())
    }

    private static func timeline(now: Date) -> Timeline<LyricsWidgetEntry> {
        guard let s = loadSnapshot() else {
            // No data yet: static placeholder, re-check in 10 minutes.
            return Timeline(
                entries: [LyricsWidgetEntry(date: now, snapshot: nil, currentLine: "", nextLine: "", prevLine: "", artwork: nil)],
                policy: .after(now + 600)
            )
        }

        var entries: [LyricsWidgetEntry] = [entry(at: now, snapshot: s)]

        if s.isPlaying, !s.lines.isEmpty {
            // One entry per UPCOMING lyric change — WidgetKit advances
            // through them on its own, no reloads required.
            for line in s.lines {
                let lineDate = s.writtenAt + (line.t - s.playheadAtWrite)
                if lineDate > now, lineDate <= now + Self.horizon {
                    entries.append(entry(at: lineDate, snapshot: s))
                }
            }
        }

        // Frozen states (paused / no timed lines) only need a slow re-check;
        // moving states refresh right after the last precomputed lyric.
        let lastDate = entries.count > 1 ? entries[entries.count - 1].date : now + 300
        return Timeline(entries: entries, policy: .after(lastDate + 2))
    }
}

// MARK: - View

struct LyricsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LyricsWidgetEntry

    private var isMedium: Bool { family == .systemMedium }

    var body: some View {
        VStack(alignment: .leading, spacing: isMedium ? 8 : 6) {
            if let s = entry.snapshot {
                header(for: s)

                // Spotify-style stack: dim previous → bold current → faded next
                if !entry.prevLine.isEmpty {
                    Text(entry.prevLine)
                        .font(AppFonts.carplayNext)
                        .foregroundStyle(AppColors.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text(entry.currentLine.isEmpty ? "—" : entry.currentLine)
                    .font(isMedium
                          ? AppFonts.carplayActive
                          : .system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !entry.nextLine.isEmpty && showNextLine {
                    Text(entry.nextLine)
                        .font(AppFonts.carplayNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(isMedium ? 2 : 1)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(AppColors.container, for: .widget)
    }

    /// Settings → "Show upcoming line" (stored in the App Group).
    private var showNextLine: Bool {
        UserDefaults(suiteName: LyricsWidgetProvider.groupID)?
            .object(forKey: "widgetShowUpcoming") as? Bool ?? true
    }

    private func header(for s: LyricsWidgetSnapshot) -> some View {
        HStack(spacing: 6) {
            if let data = entry.artwork, let img = UIImage(data: data) {
                // Concept C artwork thumbnail
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: isMedium ? 34 : 26, height: isMedium ? 34 : 26)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Circle()
                            .fill(s.isPlaying ? AppColors.accent : AppColors.statusPaused)
                            .frame(width: 7, height: 7)
                            .padding(2)
                            .background(Circle().fill(AppColors.container))
                    }
            } else {
                Circle()
                    .fill(s.isPlaying ? AppColors.accent : AppColors.statusPaused)
                    .frame(width: 6, height: 6)
            }
            Text(isMedium && !s.artistName.isEmpty
                 ? "\(s.trackTitle) — \(s.artistName)"
                 : s.trackTitle)
                .font(AppFonts.carplayNext)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: s.isPlaying ? "music.note" : "pause.fill")
                .font(.caption2)
                .foregroundStyle(s.isPlaying ? AppColors.accent : AppColors.statusPaused)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                    .foregroundStyle(AppColors.accent)
                Text("CarPlay Lyrics")
                    .font(AppFonts.carplayNext)
                    .foregroundStyle(AppColors.textSecondary)
            }
            Text("Open the app and tap Start Sync")
                .font(AppFonts.carplayNext)
                .foregroundStyle(AppColors.textMuted)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Widget

struct LyricsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: LyricsWidgetProvider.kind, provider: LyricsWidgetProvider()) { entry in
            LyricsWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing Lyrics")
        .description("The current lyric on your CarPlay dashboard and Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Previews

#Preview("Small", as: .systemSmall) {
    LyricsWidget()
} timeline: {
    LyricsWidgetEntry.preview
}

#Preview("Medium", as: .systemMedium) {
    LyricsWidget()
} timeline: {
    LyricsWidgetEntry.preview
}
