import Foundation

/// Pure, side-effect-free lyric synchronization math.
///
/// Extracted from `NowPlayingManager` so every rule in the sync spec can be
/// unit-tested (`CarPlayLyricsTests`). The engine is stateless: output is a
/// pure function of (lines, playback position, offset).
///
/// Contract:
/// - The **playback position is the source of truth** — the engine never
///   advances time itself; callers sample the real, authorized position.
/// - `offset` (user-adjustable, −2.0…+2.0 s) is applied exactly once, here.
/// - Malformed timestamps (NaN, infinite, negative) are dropped, not trusted.
/// - Pause/resume and seeking need no engine state: they change the position
///   the caller feeds in.
enum LyricsSyncEngine {

    struct Snapshot: Equatable {
        /// false when there are no usable lines (caller renders idle /
        /// instrumental / error states itself).
        var hasLines: Bool
        /// nil when the position is before the first timestamp.
        var currentIndex: Int?
        var currentText: String
        var nextText: String
        /// Sanitized (sorted, invalid entries removed) lines for display.
        var lines: [LyricLine]
    }

    static let empty = Snapshot(
        hasLines: false, currentIndex: nil,
        currentText: "", nextText: "", lines: []
    )

    /// Drops malformed entries and sorts by timestamp.
    static func sanitize(_ lines: [LyricLine]) -> [LyricLine] {
        lines
            .filter { $0.timestamp.isFinite && $0.timestamp >= 0 }
            .sorted { $0.timestamp < $1.timestamp }
    }

    /// Active-line selection from an authoritative playback position.
    ///
    /// - Parameters:
    ///   - lines: lyric timeline for the CURRENT track only (callers must
    ///     invalidate old lines on track change).
    ///   - position: raw playback position in seconds.
    ///   - offset: user sync offset in seconds (added once).
    static func snapshot(
        lines: [LyricLine],
        position: TimeInterval,
        offset: Double
    ) -> Snapshot {
        let usable = sanitize(lines)
        guard !usable.isEmpty else { return empty }

        // Never trust a garbage clock.
        var pos = position.isFinite ? position : 0
        if pos < 0 { pos = 0 }                      // clamp: before zero = start
        let off = offset.isFinite ? offset : 0
        let effective = pos + off

        var idx: Int? = nil
        for (i, line) in usable.enumerated() where line.timestamp <= effective {
            idx = i
        }

        guard let i = idx else {
            // Position is before the first timestamp: show the first line as
            // current and the second as upcoming (matches app behavior).
            return Snapshot(
                hasLines: true,
                currentIndex: nil,
                currentText: usable[0].text,
                nextText: usable.count > 1 ? usable[1].text : "",
                lines: usable
            )
        }

        return Snapshot(
            hasLines: true,
            currentIndex: i,
            currentText: usable[i].text,
            nextText: (i + 1 < usable.count) ? usable[i + 1].text : "",
            lines: usable
        )
    }
}
