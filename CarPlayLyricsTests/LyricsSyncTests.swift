import XCTest

/// File-scope helper (must not be an instance method: stored properties
/// initialize before `self` exists).
private func line(_ t: Double, _ s: String) -> LyricLine {
    LyricLine(timestamp: t, text: s)
}

/// Unit tests for the extracted synchronization engine + LRC parsing.
/// Compiled directly against LyricsSyncEngine / LyricsService / LyricsModels
/// (see project.yml test target sources).
final class LyricsSyncTests: XCTestCase {

    private let trackA = [
        line(0, "A one"), line(5, "A two"), line(10, "A three"), line(15, "A four"),
    ]
    private let trackB = [
        line(1, "B one"), line(6, "B two"), line(12, "B three"),
    ]

    // MARK: - Active-line selection

    func testSelectsLineWhoseTimestampPassed() {
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: 7, offset: 0)
        XCTAssertTrue(snap.hasLines)
        XCTAssertEqual(snap.currentIndex, 1)
        XCTAssertEqual(snap.currentText, "A two")
        XCTAssertEqual(snap.nextText, "A three")
    }

    func testBoundaryIsInclusive() {
        // Position exactly on a timestamp selects THAT line, not the next.
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: 10, offset: 0)
        XCTAssertEqual(snap.currentIndex, 2)
        XCTAssertEqual(snap.currentText, "A three")
    }

    func testBeforeFirstLineShowsFirstAsCurrent() {
        // First line starts at 5s, so position 0.5 is BEFORE any timestamp.
        let lateStart = [line(5, "late one"), line(10, "late two")]
        let snap = LyricsSyncEngine.snapshot(lines: lateStart, position: 0.5, offset: 0)
        XCTAssertNil(snap.currentIndex)
        XCTAssertEqual(snap.currentText, "late one")
        XCTAssertEqual(snap.nextText, "late two")
    }

    func testLastLineHasEmptyNext() {
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: 99, offset: 0)
        XCTAssertEqual(snap.currentText, "A four")
        XCTAssertEqual(snap.nextText, "")
    }

    // MARK: - Offset (applied exactly once)

    func testPositiveOffsetMovesSelectionEarlier() {
        // +2s offset means lyrics run 2s EARLIER relative to the position:
        // at position 12, effective 14 still -> line 2; offset pushes into line 3.
        let base = LyricsSyncEngine.snapshot(lines: trackA, position: 12, offset: 0)
        let shifted = LyricsSyncEngine.snapshot(lines: trackA, position: 12, offset: 4)
        XCTAssertEqual(base.currentIndex, 2)
        XCTAssertEqual(shifted.currentIndex, 3)
    }

    func testNegativeOffsetDelaysSelection() {
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: 6, offset: -4)
        // effective 2 -> still line 0
        XCTAssertEqual(snap.currentIndex, 0)
        XCTAssertEqual(snap.currentText, "A one")
    }

    func testOffsetIsNotAppliedTwice() {
        // If offset were applied both by caller and engine, position 4 + 6
        // would compute effective 16 (line 3) instead of the correct 10 (line 2).
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: 4, offset: 6)
        XCTAssertEqual(snap.currentIndex, 2)   // effective 10 -> "A three"
    }

    // MARK: - Pause / seek / track change (stateless by design)

    func testPauseIsJustAFrozenPosition() {
        // Paused at 7 for "an hour": same input, same output — no engine state.
        let a = LyricsSyncEngine.snapshot(lines: trackA, position: 7, offset: 0)
        let b = LyricsSyncEngine.snapshot(lines: trackA, position: 7, offset: 0)
        XCTAssertEqual(a, b)
    }

    func testSeekJumpPicksLineAtDestination() {
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: 14.9, offset: 0)
        XCTAssertEqual(snap.currentText, "A three")
    }

    func testTrackChangeUsesOnlyNewTrackLines() {
        // Old lines are invalidated by the CALLER; the engine must render
        // purely from what it's given.
        let snap = LyricsSyncEngine.snapshot(lines: trackB, position: 7, offset: 0)
        XCTAssertEqual(snap.currentText, "B two")
        XCTAssertFalse(snap.lines.contains { $0.text.hasPrefix("A") })
    }

    // MARK: - Malformed data (spec: never trust the clock)

    func testMalformedTimestampsAreDropped() {
        let dirty = [
            line(.nan, "nan"), line(-5, "negative"),
            line(.infinity, "inf"), line(3, "valid"),
        ]
        let snap = LyricsSyncEngine.snapshot(lines: dirty, position: 10, offset: 0)
        XCTAssertEqual(snap.lines.count, 1)
        XCTAssertEqual(snap.currentText, "valid")
    }

    func testLinesAreSortedByTimestamp() {
        let unordered = [line(9, "late"), line(1, "early"), line(5, "mid")]
        let snap = LyricsSyncEngine.snapshot(lines: unordered, position: 10, offset: 0)
        XCTAssertEqual(snap.lines.map(\.text), ["early", "mid", "late"])
    }

    func testNegativePositionIsClampedToZero() {
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: -100, offset: 0)
        XCTAssertEqual(snap.currentText, "A one")
    }

    func testGarbagePositionFallsBackToStart() {
        let snap = LyricsSyncEngine.snapshot(lines: trackA, position: .nan, offset: 0)
        XCTAssertEqual(snap.currentText, "A one")
    }

    func testEmptyLinesMeansNoData() {
        let snap = LyricsSyncEngine.snapshot(lines: [], position: 5, offset: 0)
        XCTAssertFalse(snap.hasLines)
        XCTAssertEqual(snap, LyricsSyncEngine.empty)
    }

    // MARK: - LRC parsing

    func testParseBasicLRC() {
        let lrc = """
        [ti:Midnight City]
        [ar:M83]
        [00:00.00]Waiting on the city lights
        [00:05.50]to show me where the night ends
        [00:11.00]Neon rivers running through me
        """
        let lines = LyricsService.parseLRC(lrc)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].timestamp, 0, accuracy: 0.001)
        XCTAssertEqual(lines[1].timestamp, 5.5, accuracy: 0.001)
        XCTAssertEqual(lines[1].text, "to show me where the night ends")
        XCTAssertEqual(lines[2].timestamp, 11, accuracy: 0.001)
    }

    func testParseIgnoresMetadataAndGarbage() {
        let lrc = """
        [ti:Song]
        [offset:+300]
        not a lyric line
        [00:02.00]real line
        """
        let lines = LyricsService.parseLRC(lrc)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "real line")
    }

    func testParseMillisecondPrecision() {
        let lines = LyricsService.parseLRC("[00:01.250]quarter")
        XCTAssertEqual(lines[0].timestamp, 1.25, accuracy: 0.0001)
    }

    func testParseEmptyStringIsEmpty() {
        XCTAssertTrue(LyricsService.parseLRC("").isEmpty)
    }

    // MARK: - Plain lyrics fallback (no timestamps -> synthetic 4s grid)

    func testPlainLyricsBecomeTimedLines() {
        let response = LRCLibResponse(syncedLyrics: nil, plainLyrics: "one\ntwo\nthree")
        let lines = LyricsService.lines(from: response)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[1].timestamp, 4, accuracy: 0.001)
    }

    func testSyncedLyricsWinOverPlain() {
        let response = LRCLibResponse(
            syncedLyrics: "[00:02.00]synced",
            plainLyrics: "plain"
        )
        let lines = LyricsService.lines(from: response)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "synced")
    }

    // MARK: - Local import round-trip (spec fallback #1)

    func testImportedLRCIsStoredAndRetrievedOffline() {
        let service = LyricsService()
        let lrc = "[00:03.00]imported line"
        service.save(lrcText: lrc, track: "UnitTestSong", artist: "UnitTestArtist")

        // Cache-first path: must resolve WITHOUT any network call.
        let exp = expectation(description: "cache hit")
        Task {
            let result = await service.fetch(track: "UnitTestSong", artist: "UnitTestArtist")
            if case .lines(let lines, _) = result {
                XCTAssertEqual(lines.count, 1)
                XCTAssertEqual(lines[0].text, "imported line")
                XCTAssertEqual(lines[0].timestamp, 3, accuracy: 0.001)
            } else {
                XCTFail("Expected cache hit, got \(result)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5)
    }
}
