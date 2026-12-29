import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One planned widget timeline entry. Pure data (no WidgetKit) so the
/// generation rules are unit-testable — spec 3 asks for tests of timeline
/// generation, offset widgets, pause freeze, resume re-anchor, seek,
/// track change and end-of-song.
struct PlannedWidgetEntry: Equatable {
    /// Wall-clock time this entry becomes current.
    var date: Date
    /// Index into the snapshot's sorted lines that this entry renders.
    var currentIndex: Int
    var currentLine: String
    /// Next line (index + 1); empty at end of song.
    var line1: String
    /// Line after next (index + 2); empty at end of song.
    var line2: String
    var isPlaying: Bool
}

/// Precomputes the WHOLE remaining song as future-dated timeline entries.
/// WidgetKit advances through them by date with no app running, which is
/// why both widgets keep moving while the iPhone is locked — the Live
/// Activity cannot do that (no free local scheduled updates, no push
/// without a server). That is the root-cause fix for "lyrics freeze when
/// the screen locks": progression no longer depends on the app's wake
/// timer at all; the timer only drives foreground UI and the Live
/// Activity (best effort, documented in the README).
///
/// Rules (spec 1):
///  * Entries carry `currentIndex`; "Verse Current" renders lines[i] and
///    "Verse Next" renders lines[i+1] and lines[i+2] — offset by index,
///    so the two widgets can never show the same line.
///  * Paused => a single frozen entry (nothing advances).
///  * End of song => empty `line1`/`line2` (rendered as "♪").
///  * Whole-song cap: a typical song is under 120 lines.
enum WidgetTimelinePlanner {

    /// Whole-song cap. The app regenerates the timeline on resume, seek
    /// and track change anyway, so nothing is lost by capping.
    static let maxEntries = 120

    static func plan(
        snapshot: LyricsWidgetSnapshot,
        now: Date = Date(),
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> [PlannedWidgetEntry] {
        let lines = snapshot.lines.sorted { $0.t < $1.t }

        // No timed lines (instrumental / plain / none): one static entry
        // carrying whatever the app last showed.
        guard !lines.isEmpty else {
            return [PlannedWidgetEntry(
                date: now,
                currentIndex: 0,
                currentLine: snapshot.currentLine,
                line1: snapshot.nextLine,
                line2: "",
                isPlaying: snapshot.isPlaying
            )]
        }

        let playhead = resolvedPlayhead(snapshot: snapshot, now: now, uptime: uptime)
        // nil = playhead is before the first line; the app shows the
        // first line as current there, so the widgets do too.
        let index = currentIndex(of: lines, playhead: playhead) ?? 0
        let first = entry(lines: lines, index: index,
                          isPlaying: snapshot.isPlaying, date: now)

        // Paused: freeze on one entry so nothing advances until the app
        // writes a resumed snapshot (spec: "on pause, reload a single
        // frozen entry").
        guard snapshot.isPlaying else { return [first] }

        var entries: [PlannedWidgetEntry] = [first]
        for i in (index + 1)..<lines.count {
            if entries.count >= maxEntries { break }
            // Wall-clock date when the playhead (moving at 1x from `now`)
            // reaches this line. Derived from `now` and the resolved
            // playhead, so dates can never disagree with the rendering.
            let date = now.addingTimeInterval(lines[i].t - playhead)
            guard date > now else { continue }   // already passed (late reload)
            entries.append(entry(lines: lines, index: i, isPlaying: true, date: date))
        }
        return entries
    }

    // MARK: - Anchor resolution

    /// Playhead (offset-applied seconds) at `uptime`/`now`.
    ///
    /// Prefers the monotonic anchor so a wall-clock jump while the phone
    /// is locked cannot shift the lines. Falls back to wall-clock
    /// extrapolation for v1 snapshots (Verse 4.0 and earlier) that
    /// recorded no anchor, and when the monotonic clock was reset by a
    /// reboot (`uptime < anchorUptime`).
    static func resolvedPlayhead(
        snapshot: LyricsWidgetSnapshot,
        now: Date,
        uptime: TimeInterval
    ) -> Double {
        guard snapshot.anchorUptime > 0, uptime >= snapshot.anchorUptime else {
            let elapsed = max(0, now.timeIntervalSince(snapshot.writtenAt))
            return snapshot.anchorPos + (snapshot.isPlaying ? elapsed : 0)
        }
        guard snapshot.isPlaying else { return snapshot.anchorPos }
        return snapshot.anchorPos + (uptime - snapshot.anchorUptime)
    }

    /// Last line whose start has passed — the same binary search the app
    /// uses (`LyricsSyncEngine.snapshot`), so widget and app always agree.
    /// nil = playhead is before the first line; the app then shows the
    /// first line as current, so the widgets do the same.
    static func currentIndex(of lines: [TimedLine], playhead: Double) -> Int? {
        var lo = 0, hi = lines.count - 1, idx: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].t <= playhead {
                idx = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return idx
    }

    private static func entry(
        lines: [TimedLine],
        index: Int,
        isPlaying: Bool,
        date: Date
    ) -> PlannedWidgetEntry {
        let i = max(0, min(index, lines.count - 1))
        return PlannedWidgetEntry(
            date: date,
            currentIndex: i,
            currentLine: lines[i].s,
            line1: i + 1 < lines.count ? lines[i + 1].s : "",
            line2: i + 2 < lines.count ? lines[i + 2].s : "",
            isPlaying: isPlaying
        )
    }
}

// MARK: - Auto-fit sizing (spec 2: big text, never an ellipsis)

/// Font sizing for widget lyric text. The base size is chosen per line so
/// the text fits `lineLimit` lines of the widget's content width at the
/// *base* size — `minimumScaleFactor` stays as a safety net, so a lyric
/// ellipsizes only if it is physically impossible to fit.
///
/// Geometry is asserted in `WidgetTimelineTests` (no screenshots are
/// claimed — there is no device in CI, only honest math).
enum WidgetTextFit {

    /// Conservative average glyph width for SF Rounded Bold, as a
    /// fraction of the point size. Slightly wider than reality (~0.52)
    /// so the fitted base errs small; `minimumScaleFactor` then has a
    /// 45% buffer to correct the other way, which is what makes an
    /// ellipsis effectively impossible for realistic lyrics.
    static let avgCharWidthFactor: CGFloat = 0.55

    /// Content width of the widget text box (155pt systemSmall /
    /// 345pt systemMedium minus ~16pt of padding).
    static let smallContentWidth: CGFloat = 139
    static let mediumContentWidth: CGFloat = 329

    /// Largest / smallest base sizes (spec 2: Current 28-32pt, Next
    /// 20-22pt). The floor bounds how small the base may get — beyond
    /// the floor `minimumScaleFactor` keeps shrinking to fit, so the
    /// floor is readability, not a truncation point.
    static let currentMaxSmall: CGFloat = 28
    static let currentMaxMedium: CGFloat = 32
    static let nextMaxSmall: CGFloat = 20
    static let nextMaxMedium: CGFloat = 22
    static let baseFloor: CGFloat = 10

    static let currentMinScale: CGFloat = 0.55
    static let nextMinScale: CGFloat = 0.6

    /// Base point size for a line in "Verse Current".
    static func currentBaseSize(characterCount: Int, systemSmall: Bool) -> CGFloat {
        fittedBase(
            characterCount: characterCount,
            maximum: systemSmall ? currentMaxSmall : currentMaxMedium,
            contentWidth: systemSmall ? smallContentWidth : mediumContentWidth
        )
    }

    /// Base point size for a line in "Verse Next".
    static func nextBaseSize(characterCount: Int, systemSmall: Bool) -> CGFloat {
        fittedBase(
            characterCount: characterCount,
            maximum: systemSmall ? nextMaxSmall : nextMaxMedium,
            contentWidth: systemSmall ? smallContentWidth : mediumContentWidth
        )
    }

    /// Largest size at which `characterCount` average-width glyphs fit
    /// `lineLimit` lines of `contentWidth`, clamped to [floor, maximum].
    static func fittedBase(
        characterCount: Int,
        maximum: CGFloat,
        contentWidth: CGFloat,
        lineLimit: Int = 2
    ) -> CGFloat {
        let count = CGFloat(Swift.max(1, characterCount))
        let perLine = contentWidth / (count * avgCharWidthFactor)
        let needed = perLine * CGFloat(lineLimit)
        return Swift.min(maximum, Swift.max(baseFloor, needed))
    }

    /// How many lines `text` needs at `size` after `minScale` — used by
    /// tests to prove a long line wraps inside `lineLimit` instead of
    /// ellipsizing.
    static func estimatedLinesNeeded(
        _ text: String,
        size: CGFloat,
        minScale: CGFloat,
        contentWidth: CGFloat
    ) -> Int {
        let effective = max(size * minScale, 1)
        let width = CGFloat(max(1, text.count)) * effective * avgCharWidthFactor
        return max(1, Int((width / max(contentWidth, 1)).rounded(.up)))
    }
}
