import Foundation

/// Pure lyric synchronization math. Position is the source of truth;
/// offset is applied exactly once, here. Binary search keeps this cheap
/// even on a 0.25s tick. Word index is derived the same way.
enum LyricsSyncEngine {

    struct Snapshot: Equatable {
        var hasLines: Bool
        var currentIndex: Int?
        var currentText: String
        var nextText: String
        var previousText: String
        /// Index into the current line's `words`, nil when no word timing.
        var activeWordIndex: Int?
        var lines: [LyricLine]
    }

    static let empty = Snapshot(
        hasLines: false, currentIndex: nil, currentText: "",
        nextText: "", previousText: "", activeWordIndex: nil, lines: []
    )

    static func sanitize(_ lines: [LyricLine]) -> [LyricLine] {
        lines
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 }
            .sorted { $0.timestamp < $1.timestamp }
    }

    static func snapshot(
        lines: [LyricLine],
        position: TimeInterval,
        offset: Double
    ) -> Snapshot {
        let usable = sanitize(lines)
        guard !usable.isEmpty else { return empty }

        var pos = position.isFinite ? position : 0
        if pos < 0 { pos = 0 }
        let effective = pos + (offset.isFinite ? offset : 0)

        // Binary search: last line with timestamp <= effective.
        var lo = 0, hi = usable.count - 1, idx: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if usable[mid].timestamp <= effective {
                idx = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }

        guard let i = idx else {
            return Snapshot(
                hasLines: true, currentIndex: nil,
                currentText: usable[0].text,
                nextText: usable.count > 1 ? usable[1].text : "",
                previousText: "", activeWordIndex: nil, lines: usable
            )
        }

        var wordIndex: Int? = nil
        let words = usable[i].words
        if !words.isEmpty {
            var wLo = 0, wHi = words.count - 1
            while wLo <= wHi {
                let mid = (wLo + wHi) / 2
                if words[mid].timestamp <= effective {
                    wordIndex = mid
                    wLo = mid + 1
                } else {
                    wHi = mid - 1
                }
            }
        }

        return Snapshot(
            hasLines: true,
            currentIndex: i,
            currentText: usable[i].text,
            nextText: i + 1 < usable.count ? usable[i + 1].text : "",
            previousText: i > 0 ? usable[i - 1].text : "",
            activeWordIndex: wordIndex,
            lines: usable
        )
    }

    /// Jump beyond this (seconds) between the anchor prediction and the
    /// newly reported position counts as a seek and must snap immediately.
    static let seekThreshold: TimeInterval = 1.5

    /// Detects a seek/skip: reported position jumped far from where the
    /// previous sample plus elapsed wall time says it should be.
    static func isSeek(
        previousPosition: TimeInterval,
        previousSampleDate: Date,
        newPosition: TimeInterval,
        wasPlaying: Bool,
        now: Date = Date()
    ) -> Bool {
        guard wasPlaying else { return abs(newPosition - previousPosition) > seekThreshold }
        let expected = previousPosition + now.timeIntervalSince(previousSampleDate)
        return abs(newPosition - expected) > seekThreshold
    }

    // MARK: - Monotonic anchor decisions (pure, unit-tested)

    /// How a freshly reported playback position relates to the monotonic
    /// anchor prediction. The manager re-anchors in every case; the kind
    /// decides how the visible line may change.
    enum SampleKind: Equatable {
        /// First sample, pause or resume: trust the reported position outright.
        case reanchor
        /// Reported position jumped > `seekThreshold`: snap to the correct
        /// line in the same update.
        case seek
        /// Small error (< `seekThreshold`): re-anchor silently — the line
        /// only moves if the boundary actually crossed, never oscillates.
        case drift
    }

    static func classifySample(
        reported: TimeInterval,
        predicted: TimeInterval,
        wasPlaying: Bool,
        isPlaying: Bool
    ) -> SampleKind {
        // Pause/resume boundaries: the anchor is frozen or restarted from
        // the reported position, not compared against a moving prediction.
        guard wasPlaying, isPlaying else { return .reanchor }
        return abs(reported - predicted) > seekThreshold ? .seek : .drift
    }

    /// Adaptive wake delay (seconds) for the next UI tick — `nil` means
    /// "no timer at all" (paused). Wake lands just before the next lyric
    /// event (line or karaoke word); mid-line wakes are slow and only
    /// keep the progress readout/track-change detection alive.
    static func nextWakeInterval(
        playing: Bool,
        hasTrack: Bool,
        position: TimeInterval,
        nextEventAt: TimeInterval?
    ) -> TimeInterval? {
        // No track yet: slow probe so a newly started song is noticed.
        guard hasTrack else { return 2.5 }
        // Paused: no timer at all. Resume comes from playback
        // notifications / scene / screen events (see NowPlayingManager).
        guard playing else { return nil }
        // No timed events (loading / instrumental / error): slow probe.
        guard let nextEventAt else { return 2.5 }
        let toEvent = nextEventAt - position
        // Wake ~60ms before the event so the line lands on time; clamp
        // between 0.1s (no busy loop) and 1.0s (slow mid-line).
        return min(max(toEvent - 0.06, 0.1), 1.0)
    }
}
