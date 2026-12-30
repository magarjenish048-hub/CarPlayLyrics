import XCTest
import Foundation
import CoreGraphics

/// Spec 3 tests: timeline generation, offset widgets, pause freeze,
/// resume re-anchor, seek, track change, end-of-song — plus the spec 2
/// font-fit geometry.
///
/// HONEST NOTE: no screenshot evidence is claimed. CI has no device, so
/// the "never an ellipsis" requirement is proven with layout math
/// assertions instead (fitted base size + minimum-scale range), which is
/// what actually decides whether SwiftUI truncates.
final class WidgetTimelineTests: XCTestCase {

    // MARK: - Helpers

    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    /// Distinct texts at 0, 4, 8, ... seconds.
    private func timedLines(_ texts: [String], step: TimeInterval = 4) -> [TimedLine] {
        texts.enumerated().map { index, text in
            TimedLine(t: Double(index) * step, s: text)
        }
    }

    private func songLines(_ count: Int, step: TimeInterval = 4) -> [TimedLine] {
        (0..<count).map { TimedLine(t: Double($0) * step, s: "line \($0)") }
    }

    private func snapshot(
        lines: [TimedLine],
        isPlaying: Bool = true,
        anchorPos: Double = 0,
        anchorUptime: TimeInterval = 100,
        writtenAt: Date? = nil,
        currentLine: String = "",
        nextLine: String = ""
    ) -> LyricsWidgetSnapshot {
        LyricsWidgetSnapshot(
            trackID: "artist|title",
            trackTitle: "Title",
            artistName: "Artist",
            anchorUptime: anchorUptime,
            anchorPos: anchorPos,
            isPlaying: isPlaying,
            writtenAt: writtenAt ?? now,
            currentLine: currentLine,
            nextLine: nextLine,
            lines: lines
        )
    }

    // MARK: - Timeline generation

    func testTimelineCoversEveryRemainingLine() {
        let lines = timedLines(["a", "b", "c", "d", "e"])   // 0, 4, 8, 12, 16
        let snap = snapshot(lines: lines, anchorPos: 0, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)

        XCTAssertEqual(entries.count, 5, "one entry per line of the song")
        XCTAssertEqual(entries.map(\.currentLine), ["a", "b", "c", "d", "e"])

        // Dates ascend and land exactly on the line timestamps.
        XCTAssertEqual(entries[0].date, now)
        XCTAssertEqual(entries[1].date.timeIntervalSince(now), 4, accuracy: 0.001)
        XCTAssertEqual(entries[4].date.timeIntervalSince(now), 16, accuracy: 0.001)
    }

    func testPlannedDatesFollowTheAnchorPosition() {
        // Anchor says the playhead sits on line 1 (4s); entries for the
        // rest of the song are dated from there, not from line 0.
        let lines = timedLines(["a", "b", "c", "d", "e"])
        let snap = snapshot(lines: lines, anchorPos: 4, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)

        XCTAssertEqual(entries[0].currentLine, "b")
        XCTAssertEqual(entries[1].currentLine, "c")
        XCTAssertEqual(entries[1].date.timeIntervalSince(now), 4, accuracy: 0.001)
        XCTAssertEqual(entries[3].date.timeIntervalSince(now), 12, accuracy: 0.001)
    }

    func testLateReloadSkipsLinesThatAlreadyPassed() {
        // The app wrote at playhead 0; the system reloads 10s later. Lines
        // that started in the past are not re-scheduled — the entry at
        // `now` already shows the right line.
        let lines = timedLines(["a", "b", "c", "d", "e"])
        let snap = snapshot(lines: lines, anchorPos: 0, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(
            snapshot: snap, now: now.addingTimeInterval(10), uptime: 110
        )

        XCTAssertEqual(entries[0].currentLine, "c", "playhead 10s -> line index 2")
        XCTAssertEqual(entries.count, 3, "only c, d, e remain")
        // "d" starts at 12s of song time = 2s after this late reload.
        XCTAssertEqual(entries[1].date.timeIntervalSince(now), 12, accuracy: 0.001)
    }

    func testTimelineIsCappedForVeryLongSongs() {
        let snap = snapshot(lines: songLines(500), anchorPos: 0, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)
        XCTAssertEqual(entries.count, WidgetTimelinePlanner.maxEntries)
    }

    // MARK: - The two widgets never duplicate a line

    func testCurrentAndNextWidgetsNeverShowTheSameLine() {
        let lines = timedLines(["a", "b", "c", "d", "e"])
        let snap = snapshot(lines: lines, anchorPos: 4, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)

        // Verse Current renders currentLine; Verse Next renders line1 and
        // line2 — offset by index, so they can never collide.
        for entry in entries {
            if !entry.line1.isEmpty {
                XCTAssertNotEqual(entry.currentLine, entry.line1)
            }
            if !entry.line2.isEmpty {
                XCTAssertNotEqual(entry.line1, entry.line2)
                XCTAssertNotEqual(entry.currentLine, entry.line2)
            }
        }
        XCTAssertEqual(entries[0].currentLine, "b")
        XCTAssertEqual(entries[0].line1, "c")
        XCTAssertEqual(entries[0].line2, "d")
    }

    // MARK: - Pause / resume

    func testPauseFreezesToASingleEntry() {
        let snap = snapshot(
            lines: timedLines(["a", "b", "c"]),
            isPlaying: false,
            anchorPos: 4,
            anchorUptime: 100
        )
        // Uptime far ahead must NOT advance a paused snapshot.
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 5_000)

        XCTAssertEqual(entries.count, 1, "paused => one frozen entry")
        XCTAssertEqual(entries[0].currentLine, "b")
        XCTAssertEqual(entries[0].date, now)
        XCTAssertFalse(entries[0].isPlaying)
    }

    func testResumeReAnchorsFromTheMonotonicAnchor() {
        let lines = timedLines(["a", "b", "c", "d", "e"])
        let snap = snapshot(lines: lines, anchorPos: 0, anchorUptime: 100)

        let early = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)
        let later = WidgetTimelinePlanner.plan(
            snapshot: snap, now: now.addingTimeInterval(8), uptime: 108
        )

        XCTAssertEqual(early[0].currentLine, "a")
        XCTAssertEqual(later[0].currentLine, "c", "8s of playback -> line index 2")
    }

    func testMonotonicAnchorIgnoresWallClockJumps() {
        // NTP/manual clock jump while locked: wall time moves an hour,
        // the monotonic clock does not — the line must not shift.
        let lines = timedLines(["a", "b", "c", "d", "e"])
        let snap = snapshot(lines: lines, anchorPos: 4, anchorUptime: 100)

        let playhead = WidgetTimelinePlanner.resolvedPlayhead(
            snapshot: snap, now: now.addingTimeInterval(3_600), uptime: 100
        )
        XCTAssertEqual(playhead, 4, accuracy: 0.001)

        let entries = WidgetTimelinePlanner.plan(
            snapshot: snap, now: now.addingTimeInterval(3_600), uptime: 100
        )
        XCTAssertEqual(entries[0].currentLine, "b")
    }

    func testRebootResetsTheMonotonicClockAndFallsBackToWallClock() {
        // Written with uptime 10_000; after a reboot uptime is small
        // again, so the planner must not trust the anchor.
        let lines = timedLines(["a", "b", "c", "d", "e"])
        let snap = snapshot(
            lines: lines, anchorPos: 4, anchorUptime: 10_000,
            writtenAt: now.addingTimeInterval(-6)
        )
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 30)

        XCTAssertEqual(entries[0].currentLine, "c", "wall-clock fallback: 4s + 6s = 10s -> index 2")
    }

    // MARK: - Seek / track change / end of song

    func testSeekRegeneratesEntriesFromTheNewAnchor() {
        let lines = songLines(25)   // 0s ... 96s
        let before = snapshot(lines: lines, anchorPos: 8, anchorUptime: 100)
        let afterSeek = snapshot(lines: lines, anchorPos: 60, anchorUptime: 200)

        let b = WidgetTimelinePlanner.plan(snapshot: before, now: now, uptime: 100)
        let a = WidgetTimelinePlanner.plan(snapshot: afterSeek, now: now, uptime: 200)

        XCTAssertEqual(b[0].currentIndex, 2, "8s / 4s step")
        XCTAssertEqual(a[0].currentIndex, 15, "seek to 60s / 4s step")
        // Only the remaining lines stay in the timeline after the seek.
        XCTAssertEqual(a.count, 25 - 15)
    }

    func testTrackChangeUsesOnlyTheNewTracksLines() {
        let newTrack = timedLines(["new one", "new two", "new three"])
        let snap = snapshot(lines: newTrack, anchorPos: 0, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)

        XCTAssertEqual(entries.map(\.currentLine), ["new one", "new two", "new three"])
        XCTAssertFalse(entries.contains { $0.currentLine.hasPrefix("old") })
        XCTAssertEqual(snap.trackID, "artist|title")
    }

    func testEndOfSongHasEmptyUpcomingLines() {
        let snap = snapshot(lines: timedLines(["only one"]), anchorPos: 10, anchorUptime: 100)
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)

        XCTAssertEqual(entries.count, 1, "nothing left to schedule")
        XCTAssertEqual(entries[0].currentLine, "only one")
        XCTAssertEqual(entries[0].line1, "", "Verse Next shows ♪ here")
        XCTAssertEqual(entries[0].line2, "")
    }

    func testNoLinesRendersTheLastKnownState() {
        let snap = snapshot(
            lines: [],
            currentLine: "♪ Instrumental / No synced lyrics",
            nextLine: ""
        )
        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].currentLine, "♪ Instrumental / No synced lyrics")
        XCTAssertEqual(entries[0].line1, "")
    }

    // MARK: - Install-over migration (Verse 4.0 snapshot still works)

    func testLegacyV1SnapshotStillDecodes() throws {
        // Byte-for-byte shape written by Verse 4.0 (build 7): no
        // schemaVersion, no monotonic anchor, `playheadAtWrite` instead,
        // and lines without an end time.
        let json = """
        {"trackTitle":"Old Song","artistName":"Old Artist","currentLine":"old current",\
        "nextLine":"old next","isPlaying":true,"playheadAtWrite":12.5,\
        "writtenAt":700000000,"lines":[{"t":0.0,"s":"old one"},{"t":4.0,"s":"old two"}]}
        """
        let snap = try JSONDecoder().decode(LyricsWidgetSnapshot.self, from: Data(json.utf8))

        XCTAssertEqual(snap.schemaVersion, 1)
        XCTAssertEqual(snap.trackTitle, "Old Song")
        XCTAssertEqual(snap.currentLine, "old current")
        XCTAssertEqual(snap.anchorUptime, 0, "v1 recorded no anchor")
        XCTAssertEqual(snap.anchorPos, 12.5, accuracy: 0.001, "mapped from playheadAtWrite")
        XCTAssertEqual(snap.trackID, "old artist|old song", "derived for v1")
        XCTAssertEqual(snap.lines.count, 2)
        XCTAssertEqual(snap.lines[0].s, "old one")
        XCTAssertNil(snap.lines[0].e, "v1 lines carry no end time")
        XCTAssertFalse(snap.isPlainLyrics)
    }

    func testLegacySnapshotPlansFromWallClock() {
        // v1 snapshot: no anchor, so the planner extrapolates from the
        // wall-clock write time (playhead 8, written 10s ago => 18s).
        let writtenAt = now.addingTimeInterval(-10).timeIntervalSinceReferenceDate
        let json = """
        {"trackTitle":"T","artistName":"A","currentLine":"a","nextLine":"b",\
        "isPlaying":true,"playheadAtWrite":8,"writtenAt":\(writtenAt),\
        "lines":[{"t":0.0,"s":"a"},{"t":4.0,"s":"b"},{"t":8.0,"s":"c"},{"t":12.0,"s":"d"}]}
        """
        guard let snap = try? JSONDecoder().decode(
            LyricsWidgetSnapshot.self, from: Data(json.utf8)
        ) else {
            return XCTFail("v1 snapshot must decode after install-over")
        }

        let entries = WidgetTimelinePlanner.plan(snapshot: snap, now: now, uptime: 100)
        XCTAssertEqual(entries[0].currentLine, "d", "8 + 10 = 18s -> last line")
        XCTAssertEqual(entries.count, 1, "only one line left after 18s")
    }

    func testSnapshotRoundTripsThroughJSON() throws {
        // What the app writes must decode to the same values in the
        // widget extension (same types, same App Group payload).
        let snap = snapshot(
            lines: [TimedLine(t: 0, s: "one", e: 4), TimedLine(t: 4, s: "two", e: nil)],
            isPlaying: true,
            anchorPos: 1.5,
            anchorUptime: 123,
            currentLine: "one",
            nextLine: "two"
        )
        let data = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(LyricsWidgetSnapshot.self, from: data)

        XCTAssertEqual(decoded.schemaVersion, LyricsWidgetSnapshot.currentSchemaVersion)
        XCTAssertEqual(decoded.anchorUptime, 123, accuracy: 0.001)
        XCTAssertEqual(decoded.anchorPos, 1.5, accuracy: 0.001)
        XCTAssertEqual(decoded.lines.count, 2)
        XCTAssertEqual(decoded.lines[0].e ?? -1, 4, accuracy: 0.001)
        XCTAssertNil(decoded.lines[1].e)
        XCTAssertTrue(decoded.isPlaying)
    }

    // MARK: - Font fit (spec 2: big text, never an ellipsis)

    func testBaseSizeMatchesTheSpecRange() {
        // Short lines get the full spec size: Current 28-32pt, Next
        // 20-22pt.
        XCTAssertEqual(WidgetTextFit.currentBaseSize(characterCount: 12, systemSmall: true), 28)
        XCTAssertEqual(WidgetTextFit.currentBaseSize(characterCount: 12, systemSmall: false), 32)
        XCTAssertEqual(WidgetTextFit.nextBaseSize(characterCount: 12, systemSmall: true), 20)
        XCTAssertEqual(WidgetTextFit.nextBaseSize(characterCount: 12, systemSmall: false), 22)
    }

    func testBaseSizeStepsDownAsLinesGetLonger() {
        var previous = CGFloat.greatestFiniteMagnitude
        for count in [12, 24, 36, 48, 60] {
            let size = WidgetTextFit.currentBaseSize(characterCount: count, systemSmall: true)
            XCTAssertLessThanOrEqual(size, previous, "size must never grow with length")
            XCTAssertGreaterThanOrEqual(size, WidgetTextFit.baseFloor)
            previous = size
        }
        XCTAssertLessThan(
            WidgetTextFit.currentBaseSize(characterCount: 60, systemSmall: true),
            WidgetTextFit.currentBaseSize(characterCount: 12, systemSmall: true)
        )
    }

    func testEveryRealisticLineFitsTwoLinesAtTheMinimumScale() {
        // The ellipsis condition: the text must fit TWO lines of the
        // widget at the smallest size SwiftUI is allowed to use. If it
        // fits there, SwiftUI scales down to it instead of truncating.
        for count in [10, 20, 30, 40, 50, 60, 70, 80] {
            for small in [true, false] {
                let width = small
                    ? WidgetTextFit.smallContentWidth
                    : WidgetTextFit.mediumContentWidth
                let base = WidgetTextFit.currentBaseSize(characterCount: count, systemSmall: small)
                let text = String(repeating: "x", count: count)

                let lines = WidgetTextFit.estimatedLinesNeeded(
                    text,
                    size: base,
                    minScale: WidgetTextFit.currentMinScale,
                    contentWidth: width
                )
                XCTAssertLessThanOrEqual(
                    lines, 2,
                    "\(count) chars (systemSmall=\(small)) needs \(lines) lines at min scale — would ellipsize"
                )
            }
        }
    }

    func testScaleRangeAbsorbsGlyphsWiderThanTheEstimate() {
        // Pessimistic check: even if real glyphs are 9% wider than the
        // fitted estimate (0.6 vs 0.55), a fitting size still exists
        // inside [minimumScaleFactor, 1.0] — so SwiftUI never has to
        // truncate. This is the honest version of "no ellipsis in any
        // test": layout math, not a claimed screenshot.
        let pessimisticFactor: CGFloat = 0.6

        for count in [10, 20, 30, 40, 50, 60, 70] {
            for small in [true, false] {
                let width = small
                    ? WidgetTextFit.smallContentWidth
                    : WidgetTextFit.mediumContentWidth
                let base = WidgetTextFit.currentBaseSize(characterCount: count, systemSmall: small)
                let widthAtFullSize = CGFloat(count) * base * pessimisticFactor
                let required = min(1, (2 * width) / widthAtFullSize)

                XCTAssertGreaterThanOrEqual(
                    required, WidgetTextFit.currentMinScale,
                    "\(count) chars (systemSmall=\(small)) needs scale \(required) below min \(WidgetTextFit.currentMinScale)"
                )
            }
        }
    }

    func testNextWidgetScaleRangeAlsoAbsorbsWideGlyphs() {
        let pessimisticFactor: CGFloat = 0.6
        for count in [10, 20, 30, 40, 50, 60, 70] {
            for small in [true, false] {
                let width = small
                    ? WidgetTextFit.smallContentWidth
                    : WidgetTextFit.mediumContentWidth
                let base = WidgetTextFit.nextBaseSize(characterCount: count, systemSmall: small)
                let widthAtFullSize = CGFloat(count) * base * pessimisticFactor
                let required = min(1, (2 * width) / widthAtFullSize)

                XCTAssertGreaterThanOrEqual(
                    required, WidgetTextFit.nextMinScale,
                    "next: \(count) chars (systemSmall=\(small)) needs scale \(required)"
                )
            }
        }
    }
}
