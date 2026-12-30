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
    /// Lyric-time start (seconds). The snapshot's playhead is stored
    /// offset-applied, so widgets compare it directly against `t`.
    var t: Double
    var s: String
    /// Lyric-time end (seconds) = the next line's start. Optional so
    /// snapshots written by Verse 4.0 and earlier (no `e` key) still decode.
    var e: Double? = nil
}

/// Widget kinds registered by the widget extension (spec 1: two widgets,
/// one app, no second mirror app). Both read the SAME App Group snapshot
/// and the SAME planned timeline, so they always show simultaneous,
/// different lines — never the same line twice.
enum VerseWidgetKind {
    /// "Verse Current" — the current line, huge. The kind name stays
    /// `LyricsWidget` from v2 so existing user widget placements survive
    /// an install-over.
    static let current = "LyricsWidget"
    /// "Verse Next" — the next two lines.
    static let next = "LyricsNextWidget"
    static let all: [String] = [current, next]
}

/// Shared app <-> widget state, written to App Group
/// `group.com.personal.carplaylyrics` under key `lyricsSnapshot`.
///
/// Schema v2 (Verse 4.1) adds a monotonic anchor and a schema version.
/// The decoder accepts v1 payloads (Verse 4.0 and earlier) field by field
/// with `decodeIfPresent`, so installing over an existing install keeps
/// working: the new widget reads the old snapshot without a crash.
struct LyricsWidgetSnapshot: Codable {
    static let currentSchemaVersion = 2

    var schemaVersion: Int
    /// Stable track key "artist|title" (lowercased) — lets the widget
    /// notice a track change even when titles repeat.
    var trackID: String
    var trackTitle: String
    var artistName: String
    /// Monotonic anchor: `anchorPos` (playhead seconds, offset applied)
    /// as of `anchorUptime` (`ProcessInfo.systemUptime`). Immune to
    /// wall-clock jumps (NTP, manual clock change) while the phone locks.
    var anchorUptime: TimeInterval
    var anchorPos: Double
    var isPlaying: Bool
    /// Wall clock of the write — the fallback anchor for v1 snapshots
    /// that recorded no monotonic anchor.
    var writtenAt: Date
    /// Last-known visible lines. Also the rendering fallback when the
    /// snapshot carries no timed lines (instrumental / plain / none).
    var currentLine: String
    var nextLine: String
    /// True when the lyrics are plain (untimed) and only paced — the
    /// widget labels this honestly instead of implying real sync.
    var isPlainLyrics: Bool
    var lines: [TimedLine]

    init(
        schemaVersion: Int = LyricsWidgetSnapshot.currentSchemaVersion,
        trackID: String,
        trackTitle: String,
        artistName: String,
        anchorUptime: TimeInterval = 0,
        anchorPos: Double = 0,
        isPlaying: Bool,
        writtenAt: Date = Date(),
        currentLine: String = "",
        nextLine: String = "",
        isPlainLyrics: Bool = false,
        lines: [TimedLine] = []
    ) {
        self.schemaVersion = schemaVersion
        self.trackID = trackID
        self.trackTitle = trackTitle
        self.artistName = artistName
        self.anchorUptime = anchorUptime
        self.anchorPos = anchorPos
        self.isPlaying = isPlaying
        self.writtenAt = writtenAt
        self.currentLine = currentLine
        self.nextLine = nextLine
        self.isPlainLyrics = isPlainLyrics
        self.lines = lines
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, trackID, trackTitle, artistName
        case anchorUptime, anchorPos, isPlaying, writtenAt
        case currentLine, nextLine, isPlainLyrics, lines
    }

    /// v1 key (Verse 4.0): offset-applied playhead at write time. It lives
    /// in its OWN key type because synthesized `encode(to:)` requires every
    /// `CodingKeys` case to match a stored property, and this one
    /// intentionally does not (it only exists for decoding old payloads).
    private enum LegacyKey: String, CodingKey {
        case playheadAtWrite
    }

    /// Migration-safe decode: every field added after v1 is read with
    /// `decodeIfPresent` and a fallback, so a snapshot written by the
    /// previously installed build still decodes (install-over safety).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        trackTitle = try c.decode(String.self, forKey: .trackTitle)
        artistName = try c.decodeIfPresent(String.self, forKey: .artistName) ?? ""
        trackID = try c.decodeIfPresent(String.self, forKey: .trackID)
            ?? "\(artistName.lowercased())|\(trackTitle.lowercased())"
        let legacy = try decoder.container(keyedBy: LegacyKey.self)
        let legacyPlayhead = try legacy.decodeIfPresent(Double.self, forKey: .playheadAtWrite)
        anchorUptime = try c.decodeIfPresent(TimeInterval.self, forKey: .anchorUptime) ?? 0
        anchorPos = try c.decodeIfPresent(Double.self, forKey: .anchorPos)
            ?? legacyPlayhead ?? 0
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        writtenAt = try c.decodeIfPresent(Date.self, forKey: .writtenAt) ?? Date()
        currentLine = try c.decodeIfPresent(String.self, forKey: .currentLine) ?? ""
        nextLine = try c.decodeIfPresent(String.self, forKey: .nextLine) ?? ""
        isPlainLyrics = try c.decodeIfPresent(Bool.self, forKey: .isPlainLyrics) ?? false
        lines = try c.decodeIfPresent([TimedLine].self, forKey: .lines) ?? []
    }
}

// MARK: - Library history (recently played / favourites, on-device only)

struct TrackRef: Codable, Hashable, Identifiable {
    var id: String { key }
    var key: String { "\(artist.lowercased())|\(title.lowercased())" }
    let title: String
    let artist: String
    var lastPlayed: Date
}
