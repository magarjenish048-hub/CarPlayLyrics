import WidgetKit
import SwiftUI

// Verse widgets — Home Screen + CarPlay (iOS 26).
//
// TWO widgets, one extension, one shared App Group snapshot (spec 1):
//   * "Verse Current" (kind `LyricsWidget`) — the current line, huge and
//     auto-fitted. Put this on the CarPlay Dashboard / Widgets page.
//   * "Verse Next"    (kind `LyricsNextWidget`) — the next two lines,
//     smaller and dimmer, so you can read ahead.
// Both render the SAME planned timeline (same dates, same `currentIndex`),
// offset by line index — they always show simultaneous, different lines
// and can never duplicate a line.
//
// Locked-phone path (spec 3): WidgetKit advances precomputed
// future-dated entries with NO app running, so lines keep moving while
// the iPhone is locked. The Live Activity (Dashboard card) cannot update
// while locked — Apple offers no free local scheduled updates and no
// push without a server. That limit is documented in the README; these
// widgets are the reliable locked-phone path.
//
// Data sharing preserved from v2: the app writes `LyricsWidgetSnapshot`
// JSON to App Group `group.com.personal.carplaylyrics`, key
// `lyricsSnapshot`, and reloads BOTH kinds (VerseWidgetKind.all).

struct LyricsEntry: TimelineEntry {
    let date: Date
    let trackTitle: String
    let artistName: String
    /// Current line (this entry's `currentIndex`).
    let currentLine: String
    /// Next line — empty at end of song.
    let line1: String
    /// Line after next — empty at end of song.
    let line2: String
    let isPlaying: Bool
    /// Plain (untimed) lyrics: shown at a rough pace, labelled honestly.
    let isPlainLyrics: Bool
    /// "Show upcoming line" Settings toggle (widgetShowUpcoming). Verse
    /// Next honours it; Verse Current has no upcoming row, so it is
    /// unaffected. Default true.
    let upcomingEnabled: Bool

    static let placeholder = LyricsEntry(
        date: Date(),
        trackTitle: "Verse",
        artistName: "Play a song, tap Start Sync",
        currentLine: "Lyrics will appear here",
        line1: "",
        line2: "",
        isPlaying: false,
        isPlainLyrics: false,
        upcomingEnabled: true
    )
}

struct LyricsTimelineProvider: TimelineProvider {
    private let appGroupID = "group.com.personal.carplaylyrics"
    private let snapshotKey = "lyricsSnapshot"

    func placeholder(in context: Context) -> LyricsEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (LyricsEntry) -> Void) {
        completion(currentEntry() ?? .placeholder)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LyricsEntry>) -> Void) {
        let now = Date()
        guard let snapshot = loadSnapshot() else {
            // No song yet: check back in 15 minutes (the app reloads
            // sooner — as soon as it writes a snapshot).
            completion(Timeline(entries: [.placeholder],
                                policy: .after(now.addingTimeInterval(15 * 60))))
            return
        }

        // Whole remaining song, precomputed. WidgetKit walks these by
        // date with the app suspended — this is what keeps lines moving
        // while the phone is locked.
        let showUpcoming = UserDefaults(suiteName: appGroupID)?
            .object(forKey: "widgetShowUpcoming") as? Bool ?? true
        let planned = WidgetTimelinePlanner.plan(snapshot: snapshot, now: now)
        let entries = planned.map { p in
            LyricsEntry(
                date: p.date,
                trackTitle: snapshot.trackTitle,
                artistName: snapshot.artistName,
                currentLine: p.currentLine,
                line1: p.line1,
                line2: p.line2,
                isPlaying: p.isPlaying,
                isPlainLyrics: snapshot.isPlainLyrics,
                upcomingEnabled: showUpcoming
            )
        }

        // Future-dated entries: .atEnd lets the system advance through
        // them unattended. A paused / single-entry timeline asks for a
        // gentle reload instead — that is how a resume written by the
        // app gets picked up even if the reload budget is exhausted.
        let policy: TimelineReloadPolicy = entries.count > 1
            ? .atEnd
            : .after(now.addingTimeInterval(5 * 60))
        #if DEBUG
        print("[Verse] widget timeline: \(entries.count) entries, policy=\(entries.count > 1 ? "atEnd" : "after 5m")")
        #endif
        completion(Timeline(entries: entries, policy: policy))
    }

    // MARK: - Helpers

    private func currentEntry() -> LyricsEntry? {
        guard let snapshot = loadSnapshot(),
              let p = WidgetTimelinePlanner.plan(snapshot: snapshot, now: Date()).first else {
            return nil
        }
        let showUpcoming = UserDefaults(suiteName: appGroupID)?
            .object(forKey: "widgetShowUpcoming") as? Bool ?? true
        return LyricsEntry(
            date: Date(),
            trackTitle: snapshot.trackTitle,
            artistName: snapshot.artistName,
            currentLine: p.currentLine,
            line1: p.line1,
            line2: p.line2,
            isPlaying: p.isPlaying,
            isPlainLyrics: snapshot.isPlainLyrics,
            upcomingEnabled: showUpcoming
        )
    }

    private func loadSnapshot() -> LyricsWidgetSnapshot? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(LyricsWidgetSnapshot.self, from: data)
    }
}

// MARK: - Shared chrome + background

/// Slim brand header: quote mark (matches the app icon) + VERSE + play
/// state. Kept deliberately small so the lyric owns the space (spec 2:
/// reduce header space).
private struct VerseWidgetChrome: View {
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Text("\u{201C}")
                    .font(.system(size: 18, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 15, height: 12, alignment: .topLeading)
                Circle()
                    .fill(Color(hex: 0xF6A821))
                    .frame(width: 4, height: 4)
                    .offset(x: 2, y: 2)
            }
            Text("VERSE")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.65))
            Spacer(minLength: 4)
            if !isPlaying {
                Text("PAUSED")
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(Color(hex: 0xF59E0B))
            }
            Circle()
                .fill(isPlaying ? Color(hex: 0x34D399) : Color(hex: 0xF59E0B))
                .frame(width: 6, height: 6)
                .accessibilityLabel(isPlaying ? "Playing" : "Paused")
        }
    }
}

/// Matte black like the icon, faint amber glow bottom-right — matches the
/// app icon and the original Verse widget.
private struct VerseWidgetBackground: View {
    var body: some View {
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
}

// MARK: - Verse Current (the current line, huge)

struct VerseCurrentWidgetView: View {
    var entry: LyricsEntry
    @Environment(\.widgetFamily) private var family

    private var small: Bool { family == .systemSmall }

    var body: some View {
        VStack(alignment: .center, spacing: small ? 5 : 7) {
            VerseWidgetChrome(isPlaying: entry.isPlaying)

            Spacer(minLength: 0)

            // The current line only: huge, bold, centered, auto-fitted.
            // The base size is chosen per line so it fits TWO lines of
            // this widget's width at full size; minimumScaleFactor is the
            // safety net. Realistic lyrics never ellipsize (geometry is
            // asserted in WidgetTimelineTests — no screenshots are
            // claimed, there is no device in CI).
            Text(entry.currentLine.isEmpty ? "\u{266A}" : entry.currentLine)
                .font(.system(
                    size: WidgetTextFit.currentBaseSize(
                        characterCount: entry.currentLine.count,
                        systemSmall: small
                    ),
                    weight: .bold,
                    design: .rounded
                ))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(WidgetTextFit.currentMinScale)
                .allowsTightening(true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .center)
                .layoutPriority(1)

            Spacer(minLength: 0)

            if entry.isPlainLyrics && !entry.currentLine.isEmpty {
                Text("plain lyrics · pace estimate")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }

            // Track context, one compact line (reduced from v2's two).
            Text(entry.trackTitle)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .containerBackground(for: .widget) { VerseWidgetBackground() }
        .widgetURL(URL(string: "carplaylyrics://current"))
    }
}

// MARK: - Verse Next (the next two lines)

struct VerseNextWidgetView: View {
    var entry: LyricsEntry
    @Environment(\.widgetFamily) private var family

    private var small: Bool { family == .systemSmall }

    var body: some View {
        VStack(alignment: .center, spacing: small ? 6 : 8) {
            VerseWidgetChrome(isPlaying: entry.isPlaying)

            Spacer(minLength: 0)

            if !entry.upcomingEnabled {
                // "Show upcoming line" is off in Settings — honest
                // placeholder instead of leaking the lyric.
                hiddenHint
            } else if entry.line1.isEmpty && entry.line2.isEmpty {
                // End of song / no upcoming line.
                upcoming("\u{266A}", opacity: 0.45)
            } else {
                upcoming(entry.line1, opacity: 1.0)
                if !entry.line2.isEmpty {
                    upcoming(entry.line2, opacity: 0.55)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .containerBackground(for: .widget) { VerseWidgetBackground() }
        .widgetURL(URL(string: "carplaylyrics://lyrics"))
    }

    /// One upcoming line: smaller and dimmer than the Current widget's
    /// line, second line dimmer still (spec 1). Two lines each, auto-fit
    /// like the Current widget — never an ellipsis for realistic lyrics.
    private func upcoming(_ text: String, opacity: Double) -> some View {
        Text(text)
            .font(.system(
                size: WidgetTextFit.nextBaseSize(
                    characterCount: text.count,
                    systemSmall: small
                ),
                weight: .semibold,
                design: .rounded
            ))
            .foregroundStyle(.white.opacity(opacity))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(WidgetTextFit.nextMinScale)
            .allowsTightening(true)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .center)
            .layoutPriority(1)
    }

    /// "Show upcoming line" is off in Settings: say so instead of
    /// silently showing nothing (or, worse, leaking the lyric).
    private var hiddenHint: some View {
        VStack(spacing: 4) {
            Text("\u{266A}")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
            Text("upcoming line off")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
        }
    }
}

// MARK: - Widget registrations

struct LyricsWidget: Widget {
    // Kind must stay "LyricsWidget": the app reloads timelines by this
    // name and existing user widget placements survive an install-over.
    let kind: String = VerseWidgetKind.current

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LyricsTimelineProvider()) { entry in
            VerseCurrentWidgetView(entry: entry)
        }
        .configurationDisplayName("Verse Current")
        .description("The current lyric, big enough to read at a glance. Add it to the CarPlay Dashboard next to Verse Next.")
        // systemSmall is the CarPlay Dashboard size (iOS 26); medium is
        // for the iPhone Home Screen. No disfavoredLocations: CarPlay
        // must be allowed to offer this widget.
        .supportedFamilies([.systemSmall, .systemMedium])
        .containerBackgroundRemovable(true)
    }
}

struct LyricsNextWidget: Widget {
    let kind: String = VerseWidgetKind.next

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LyricsTimelineProvider()) { entry in
            VerseNextWidgetView(entry: entry)
        }
        .configurationDisplayName("Verse Next")
        .description("The next two lines, so you can read ahead. Pairs with Verse Current — both advance together.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .containerBackgroundRemovable(true)
    }
}
