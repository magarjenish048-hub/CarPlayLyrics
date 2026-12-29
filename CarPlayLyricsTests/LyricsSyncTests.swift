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
            if case .lines(let lines, _, _) = result {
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

    // MARK: - Seek threshold + anchor classification (spec 3.2/3.3)

    func testSeekThresholdIsOneAndAHalfSeconds() {
        let now = Date()
        // Playing: prediction is previous + elapsed (1s here).
        XCTAssertFalse(LyricsSyncEngine.isSeek(
            previousPosition: 10, previousSampleDate: now.addingTimeInterval(-1),
            newPosition: 12.4, wasPlaying: true, now: now
        ))
        XCTAssertTrue(LyricsSyncEngine.isSeek(
            previousPosition: 10, previousSampleDate: now.addingTimeInterval(-1),
            newPosition: 12.6, wasPlaying: true, now: now
        ))
        // Paused: any jump beyond the same threshold is a seek.
        XCTAssertFalse(LyricsSyncEngine.isSeek(
            previousPosition: 10, previousSampleDate: now,
            newPosition: 11.4, wasPlaying: false, now: now
        ))
        XCTAssertTrue(LyricsSyncEngine.isSeek(
            previousPosition: 10, previousSampleDate: now,
            newPosition: 11.6, wasPlaying: false, now: now
        ))
    }

    func testClassifySampleCoversPauseResumeDriftAndSeek() {
        // Pause / resume boundaries re-anchor outright.
        XCTAssertEqual(
            LyricsSyncEngine.classifySample(reported: 7, predicted: 7, wasPlaying: true, isPlaying: false),
            .reanchor
        )
        XCTAssertEqual(
            LyricsSyncEngine.classifySample(reported: 7, predicted: 7, wasPlaying: false, isPlaying: true),
            .reanchor
        )
        // Small drift: silent re-anchor (no visible jump unless the line
        // actually changed). Exactly 1.5s is NOT a seek (strictly greater).
        XCTAssertEqual(
            LyricsSyncEngine.classifySample(reported: 8, predicted: 7, wasPlaying: true, isPlaying: true),
            .drift
        )
        XCTAssertEqual(
            LyricsSyncEngine.classifySample(reported: 8.5, predicted: 7, wasPlaying: true, isPlaying: true),
            .drift
        )
        // Beyond 1.5s: seek — snap to the correct line in this update.
        XCTAssertEqual(
            LyricsSyncEngine.classifySample(reported: 12, predicted: 7, wasPlaying: true, isPlaying: true),
            .seek
        )
    }

    // MARK: - Adaptive wake scheduling (spec 7.1: no timer while paused)

    func testNoTimerWhilePaused() {
        XCTAssertNil(LyricsSyncEngine.nextWakeInterval(
            playing: false, hasTrack: true, position: 7, nextEventAt: 10
        ))
    }

    func testNoTrackKeepsSlowProbe() {
        // Waiting for a track: still needs a wake, but slow.
        XCTAssertEqual(LyricsSyncEngine.nextWakeInterval(
            playing: false, hasTrack: false, position: 0, nextEventAt: nil
        ), 2.5)
    }

    func testWakeLandsJustBeforeTheNextLine() {
        let delay = LyricsSyncEngine.nextWakeInterval(
            playing: true, hasTrack: true, position: 9, nextEventAt: 10
        )
        XCTAssertNotNil(delay)
        // 10 - 9 - 0.06 = 0.94
        XCTAssertEqual(delay!, 0.94, accuracy: 0.001)
    }

    func testWakeNeverBusyLoopsAtTheBoundary() {
        let delay = LyricsSyncEngine.nextWakeInterval(
            playing: true, hasTrack: true, position: 9.99, nextEventAt: 10
        )
        XCTAssertEqual(delay, 0.1)
    }

    func testMidLineWakeIsSlowAndCapped() {
        // Far from any event: capped at the slow 1.0s mid-line cadence.
        XCTAssertEqual(LyricsSyncEngine.nextWakeInterval(
            playing: true, hasTrack: true, position: 0, nextEventAt: 40
        ), 1.0)
    }

    func testNoTimedEventsFallsBackToProbe() {
        XCTAssertEqual(LyricsSyncEngine.nextWakeInterval(
            playing: true, hasTrack: true, position: 5, nextEventAt: nil
        ), 2.5)
    }

    // MARK: - Matching: junk cleanup (spec 4.1)

    func testCleanTitleStripsJunkSuffixes() {
        XCTAssertEqual(LyricsService.cleanTitle("Song (Official Video)"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Song [Lyrics]"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Song | Official Audio"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Song (Album Version)"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Song - Live at Wembley"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Song (feat. Someone)"), "Song")
        // Plain titles survive untouched.
        XCTAssertEqual(LyricsService.cleanTitle("Shape of You"), "Shape of You")
        // Smart quotes + extra whitespace collapse.
        XCTAssertEqual(
            LyricsService.cleanTitle("\u{201C}Levitating\u{201D}   (Official Video)"),
            "Levitating"
        )
    }

    // MARK: - Matching: romanization variants (spec 4.2)

    func testRomanKeyEquatesCommonSpellingVariants() {
        XCTAssertEqual(LyricsService.romanKey("Tum Phir"), LyricsService.romanKey("Tum Fir"))
        XCTAssertEqual(LyricsService.romanKey("Jaadu"), LyricsService.romanKey("Jadu"))
        XCTAssertEqual(LyricsService.romanKey("Khoob"), LyricsService.romanKey("Khub"))
        XCTAssertEqual(LyricsService.romanKey("Prabh"), LyricsService.romanKey("Prab"))
        XCTAssertEqual(LyricsService.romanKey("Waade"), LyricsService.romanKey("Vaade"))
        // Different words stay different (normalization is not a blur).
        XCTAssertNotEqual(LyricsService.romanKey("Tum"), LyricsService.romanKey("Hum"))
    }

    // MARK: - Matching: duration scoring (spec 4.3)

    func testScorePrefersCloserDuration() {
        let close = LRCLibResponse(
            syncedLyrics: "[00:01.00]hi", plainLyrics: nil,
            trackName: "Song", artistName: "Artist", duration: 200, instrumental: false
        )
        let far = LRCLibResponse(
            syncedLyrics: "[00:01.00]hi", plainLyrics: nil,
            trackName: "Song", artistName: "Artist", duration: 240, instrumental: false
        )
        let want = 202.0
        let closeScore = LyricsService.score(close, track: "Song", artist: "Artist", duration: want)
        let farScore = LyricsService.score(far, track: "Song", artist: "Artist", duration: want)
        XCTAssertGreaterThan(closeScore, farScore)
    }

    func testScoreIsZeroForAnUnrelatedTitle() {
        let other = LRCLibResponse(
            syncedLyrics: nil, plainLyrics: "x",
            trackName: "Completely Different", artistName: "Nobody", duration: nil, instrumental: false
        )
        XCTAssertEqual(
            LyricsService.score(other, track: "Song", artist: "Artist", duration: nil), 0
        )
    }

    // MARK: - Negative cache (spec 4.4/4.6)

    func testNegativeCacheRemembersMissForSevenDays() {
        let service = LyricsService()
        service.clearCache()
        let track = "NegCacheSong\(UUID().uuidString.prefix(6))"
        service.recordMiss(track: track, artist: "Nobody")

        XCTAssertTrue(service.isNegativelyCached(track: track, artist: "Nobody"))
        XCTAssertTrue(service.isNegativelyCached(
            track: track, artist: "Nobody",
            now: Date().addingTimeInterval(6 * 24 * 60 * 60)
        ))
        // Past the 7-day TTL the miss expires and a fresh search is allowed.
        XCTAssertFalse(service.isNegativelyCached(
            track: track, artist: "Nobody",
            now: Date().addingTimeInterval(8 * 24 * 60 * 60)
        ))
        XCTAssertFalse(service.isNegativelyCached(track: track, artist: "Nobody"))
    }

    func testClearCacheRemovesNegativeEntries() {
        let service = LyricsService()
        service.clearCache()
        let track = "NegClearSong\(UUID().uuidString.prefix(6))"
        service.recordMiss(track: track, artist: "Nobody")
        XCTAssertTrue(service.isNegativelyCached(track: track, artist: "Nobody"))
        service.clearCache()
        XCTAssertFalse(service.isNegativelyCached(track: track, artist: "Nobody"))
    }

    func testNegativeCacheShortCircuitsFetchWithoutSearching() {
        let service = LyricsService()
        service.clearCache()
        // A track that definitely exists on LRCLIB: if the negative cache
        // did NOT short-circuit, fetch would return lyrics (or a network
        // failure) — never .notFound.
        service.recordMiss(track: "Yesterday", artist: "The Beatles")
        let exp = expectation(description: "short circuit")
        Task {
            let result = await service.fetch(track: "Yesterday", artist: "The Beatles")
            if case .notFound = result {
                exp.fulfill()
            } else {
                XCTFail("Expected negative-cache short circuit, got \(result)")
            }
        }
        wait(for: [exp], timeout: 5)
    }

    func testManualBypassIgnoresNegativeCache() {
        let service = LyricsService()
        service.clearCache()
        service.recordMiss(track: "Yesterday", artist: "The Beatles")
        let exp = expectation(description: "bypass")
        Task {
            let result = await service.fetch(
                track: "Yesterday", artist: "The Beatles", bypassNegativeCache: true
            )
            // Bypass performs a real lookup: .lines online, .failed offline,
            // but never the negative-cache .notFound.
            if case .notFound = result {
                XCTFail("Manual bypass must not be blocked by the negative cache")
            } else {
                exp.fulfill()
            }
        }
        wait(for: [exp], timeout: 15)
    }

    // MARK: - Match confidence (Synced / Approx indicator)

    func testResultCarriesApproximateFlagFromCachedRecord() {
        let approx = LRCLibResponse(
            syncedLyrics: "[00:01.00]hi", plainLyrics: nil,
            trackName: "Song", artistName: "Artist",
            duration: nil, instrumental: false, approximateMatch: true
        )
        if case .lines(_, _, let isApproximate) = LyricsService.result(from: approx) {
            XCTAssertTrue(isApproximate, "search-picked record must surface as Approx")
        } else {
            XCTFail("Expected lines result")
        }
        let exact = LRCLibResponse(
            syncedLyrics: "[00:01.00]hi", plainLyrics: nil,
            trackName: "Song", artistName: "Artist",
            duration: nil, instrumental: false, approximateMatch: false
        )
        if case .lines(_, _, let isApproximate) = LyricsService.result(from: exact) {
            XCTAssertFalse(isApproximate, "exact lookup must surface as Synced")
        } else {
            XCTFail("Expected lines result")
        }
    }

    func testLegacyCacheWithoutConfidenceFlagStillDecodes() {
        // Caches written by v1.x–v3.x have no `approximateMatch` key; they
        // must keep decoding (install-over data preservation) and count as
        // exact matches.
        let legacyJSON = #"{"syncedLyrics":"[00:01.00]hi","plainLyrics":null}"#
        guard let decoded = try? JSONDecoder().decode(
            LRCLibResponse.self, from: Data(legacyJSON.utf8)
        ) else {
            return XCTFail("Legacy cache entry must still decode")
        }
        if case .lines(let lines, _, let isApproximate) = LyricsService.result(from: decoded) {
            XCTAssertEqual(lines.count, 1)
            XCTAssertFalse(isApproximate)
        } else {
            XCTFail("Expected lines result")
        }
    }
}
