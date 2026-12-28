import Foundation
import ActivityKit

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let timestamp: TimeInterval
    let text: String
}

struct LyricsActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var currentLine: String
        var nextLine: String
        var isPlaying: Bool
    }

    var trackTitle: String
    var artistName: String
}

// MARK: - Widget snapshot (shared app <-> widget via App Group)

/// One lyric line in a form the widget decodes without app helpers.
struct TimedLine: Codable, Hashable {
    var t: Double   // timestamp (seconds)
    var s: String   // text
}

/// Everything the dashboard/Home Screen widget needs to compute the
/// current line on its own between app refreshes (self-ticking timeline).
struct LyricsWidgetSnapshot: Codable {
    var trackTitle: String
    var artistName: String
    var currentLine: String     // used when there are no timed lines
    var nextLine: String
    /// Line before the current one (Spotify-style 3-line stack).
    var prevLine: String
    var isPlaying: Bool
    /// Effective playhead (elapsed + offset) at the instant `writtenAt`.
    var playheadAtWrite: Double
    var writtenAt: Date
    var lines: [TimedLine]
}
