import WidgetKit
import SwiftUI

// AFTERGLOW lyrics widget — Home Screen + CarPlay (iOS 26).
//
// CarPlay shows systemSmall widgets on its Dashboard. This widget is
// optimized for that small square: current lyric big and wrapped, next
// line faded, track/artist tiny, quote-mark accent matching the app icon.
// No `disfavoredLocations` is set, so CarPlay is allowed to offer it.
//
// Honest limit: widget refresh is system-limited. The timeline below
// pre-schedules upcoming lines from the shared snapshot so lines advance
// without the app running, but iOS decides when timelines reload. The
// Live Activity on the CarPlay Dashboard is the real-time lyric card.
//
// Data sharing preserved from v2: app writes `LyricsWidgetSnapshot` JSON
// to App Group `group.com.personal.carplaylyrics`, key `lyricsSnapshot`,
// and reloads timelines of kind `LyricsWidget`.

struct LyricsEntry: TimelineEntry {
    let date: Date
    let trackTitle: String
    let artistName: String
    let currentLine: String
    let nextLine: String
    let isPlaying: Bool

    static let placeholder = LyricsEntry(
        date: Date(),
        trackTitle: "AFTERGLOW",
        artistName: "Play a song, tap Start Sync",
        currentLine: "Lyrics will appear here",
        nextLine: "",
        isPlaying: false
    )
}

struct LyricsProvider: TimelineProvider {
    private let appGroupID = "group.com.personal.carplaylyrics"
    private let snapshotKey = "lyricsSnapshot"

    func placeholder(in context: Context) -> LyricsEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (LyricsEntry) -> Void) {
        completion(currentEntry() ?? .placeholder)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LyricsEntry>) -> Void) {
        guard let snapshot = loadSnapshot() else {
            // No song yet: check back in 15 minutes, app reloads sooner.
            let retry = Date().addingTimeInterval(15 * 60)
            completion(Timeline(entries: [.placeholder], policy: .after(retry)))
            return
        }

        let now = Date()
        var entries: [LyricsEntry] = []

        if snapshot.isPlaying, !snapshot.lines.isEmpty {
            // Extrapolate playhead from when the app wrote the snapshot,
            // then pre-schedule one entry per upcoming line so the widget
            // advances on its own between system reloads.
            let elapsedSinceWrite = now.timeIntervalSince(snapshot.writtenAt)
            let playheadNow = snapshot.playheadAtWrite + max(0, elapsedSinceWrite)
            let sorted = snapshot.lines.sorted { $0.t < $1.t }

            // Current line at `now`.
            let currentIndex = sorted.lastIndex(where: { $0.t <= playheadNow })
            entries.append(entry(from: snapshot, lines: sorted, index: currentIndex, date: now))

            // Future lines, capped so the timeline stays small.
            for (offset, line) in sorted.enumerated() where line.t > playheadNow {
                if entries.count >= 24 { break }
                let fireDate = now.addingTimeInterval(line.t - playheadNow)
                entries.append(entry(from: snapshot, lines: sorted, index: offset, date: fireDate))
            }

            let reloadAfter = entries.last?.date.addingTimeInterval(30)
                ?? now.addingTimeInterval(5 * 60)
            completion(Timeline(entries: entries, policy: .after(reloadAfter)))
        } else {
            // Paused / plain lyrics: one static entry, gentle reload.
            entries.append(LyricsEntry(
                date: now,
                trackTitle: snapshot.trackTitle,
                artistName: snapshot.artistName,
                currentLine: snapshot.currentLine,
                nextLine: snapshot.nextLine,
                isPlaying: snapshot.isPlaying
            ))
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(5 * 60))))
        }
    }

    // MARK: - Helpers

    private func entry(from snapshot: LyricsWidgetSnapshot,
                       lines: [TimedLine],
                       index: Int?,
                       date: Date) -> LyricsEntry {
        let current = index.flatMap { lines.indices.contains($0) ? lines[$0].s : nil }
            ?? snapshot.currentLine
        let nextIndex = (index ?? -1) + 1
        let next = lines.indices.contains(nextIndex) ? lines[nextIndex].s : snapshot.nextLine
        return LyricsEntry(
            date: date,
            trackTitle: snapshot.trackTitle,
            artistName: snapshot.artistName,
            currentLine: current,
            nextLine: next,
            isPlaying: snapshot.isPlaying
        )
    }

    private func currentEntry() -> LyricsEntry? {
        guard let snapshot = loadSnapshot() else { return nil }
        return LyricsEntry(
            date: Date(),
            trackTitle: snapshot.trackTitle,
            artistName: snapshot.artistName,
            currentLine: snapshot.currentLine,
            nextLine: snapshot.nextLine,
            isPlaying: snapshot.isPlaying
        )
    }

    private func loadSnapshot() -> LyricsWidgetSnapshot? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(LyricsWidgetSnapshot.self, from: data)
    }
}

struct LyricsWidgetView: View {
    var entry: LyricsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 7) {
            header

            Text(entry.currentLine.isEmpty ? "♪" : entry.currentLine)
                .font(.system(size: family == .systemSmall ? 17 : 21,
                              weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(family == .systemSmall ? 4 : 3)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

            if !entry.nextLine.isEmpty {
                Text(entry.nextLine)
                    .font(.system(size: family == .systemSmall ? 12 : 14,
                                  weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            // Matte black like the icon, faint amber glow bottom-right.
            ZStack {
                Color.black
                RadialGradient(
                    colors: [Color(hex: 0xF6A821).opacity(0.28), .clear],
                    center: UnitPoint(x: 0.95, y: 1.05),
                    startRadius: 0,
                    endRadius: 190
                )
                RadialGradient(
                    colors: [Color(hex: 0x0E7490).opacity(0.22), .clear],
                    center: UnitPoint(x: 0.0, y: 0.0),
                    startRadius: 0,
                    endRadius: 170
                )
            }
        }
        .widgetURL(URL(string: "carplaylyrics://lyrics"))
    }

    private var header: some View {
        HStack(spacing: 6) {
            // Quote-mark accent, matching the app icon.
            ZStack(alignment: .bottomTrailing) {
                Text("“")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 16, alignment: .topLeading)
                Circle()
                    .fill(Color(hex: 0xF6A821))
                    .frame(width: 5, height: 5)
                    .offset(x: 3, y: 3)
            }
            Text("AFTERGLOW")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundStyle(.white.opacity(0.65))
            Spacer(minLength: 4)
            Circle()
                .fill(entry.isPlaying ? Color(hex: 0x34D399) : Color.white.opacity(0.35))
                .frame(width: 6, height: 6)
                .accessibilityLabel(entry.isPlaying ? "Playing" : "Paused")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.trackTitle)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)
            if !entry.artistName.isEmpty {
                Text(entry.artistName)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LyricsWidget: Widget {
    // Kind must stay "LyricsWidget": the app reloads timelines by this name.
    let kind: String = "LyricsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LyricsProvider()) { entry in
            LyricsWidgetView(entry: entry)
        }
        .configurationDisplayName("AFTERGLOW Lyrics")
        .description("Current lyric and next line. Add it to the CarPlay Dashboard for lyrics in the car.")
        // systemSmall is the CarPlay Dashboard size (iOS 26); medium is
        // for the iPhone Home Screen. No disfavoredLocations: CarPlay
        // must be allowed to offer this widget.
        .supportedFamilies([.systemSmall, .systemMedium])
        .containerBackgroundRemovable(true)
    }
}
