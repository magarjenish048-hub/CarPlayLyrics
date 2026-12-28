import Foundation
import ActivityKit

/// One timed word inside an enhanced-LRC line: `[00:12.34] <00:12.34>word <00:12.80>next`
struct LyricWord: Identifiable, Hashable, Codable {
    var id: String { "\(timestamp)-\(text)" }
    let timestamp: TimeInterval
    let text: String
}

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let timestamp: TimeInterval
    let text: String
    /// Empty for normal line-synced LRC; filled for enhanced (word) LRC.
    var words: [LyricWord] = []
    /// True when this line came from plain (untimed) lyrics. Timestamps are
    /// then only a rough reading pace, never presented as real sync.
    var isPlain: Bool = false
}

struct LyricsActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var currentLine: String
        var nextLine: String
        var isPlaying: Bool
        /// 0...1 through the song, -1 when duration is unknown.
        var progress: Double = -1
        var isPlainLyrics: Bool = false
    }

    var trackTitle: String
    var artistName: String
}

// MARK: - Widget snapshot (shared app <-> widget via App Group)

struct TimedLine: Codable, Hashable {
    var t: Double
    var s: String
}

struct LyricsWidgetSnapshot: Codable {
    var trackTitle: String
    var artistName: String
    var currentLine: String
    var nextLine: String
    var isPlaying: Bool
    var playheadAtWrite: Double
    var writtenAt: Date
    var lines: [TimedLine]
}

// MARK: - Library history (recently played / favourites, on-device only)

struct TrackRef: Codable, Hashable, Identifiable {
    var id: String { key }
    var key: String { "\(artist.lowercased())|\(title.lowercased())" }
    let title: String
    let artist: String
    var lastPlayed: Date
}
