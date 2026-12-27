import Foundation

struct LRCLibResponse: Codable {
    let syncedLyrics: String?
    let plainLyrics: String?
}

/// Result of a lyric lookup so the UI can distinguish
/// "no lyrics exist" from "the network failed".
enum LyricsFetchResult {
    case lines([LyricLine])
    case notFound
    case failed
}

final class LyricsService {
    private let cacheDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("LyricsCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    // MARK: - Public API

    /// Fetch synced lyrics with local disk cache first (spec §9.2).
    /// Cache key: normalized `artist|title` -> `Caches/LyricsCache/<key>.json`.
    func fetch(track: String, artist: String) async -> LyricsFetchResult {
        let url = cacheURL(track: track, artist: artist)

        // 1. Cache hit -> instant, works offline
        if let cached = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(LRCLibResponse.self, from: cached) {
            let lines = Self.lines(from: decoded)
            if !lines.isEmpty {
                return .lines(lines)
            }
        }

        // 2. Network
        guard let result = Self.endpointURL(track: track, artist: artist) else {
            return .failed
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: result)
            guard let http = response as? HTTPURLResponse else { return .failed }
            if http.statusCode == 404 {
                return .notFound
            }
            guard http.statusCode == 200 else { return .failed }
            let decoded = try JSONDecoder().decode(LRCLibResponse.self, from: data)
            let lines = Self.lines(from: decoded)

            // 3. Cache successful responses (synced or plain) for offline replay
            if !lines.isEmpty {
                try? data.write(to: url, options: .atomic)
                return .lines(lines)
            }
            return .notFound
        } catch {
            return .failed
        }
    }

    /// Backwards-compatible wrapper returning only the lines.
    func fetchSyncedLyrics(track: String, artist: String) async -> [LyricLine] {
        if case .lines(let lines) = await fetch(track: track, artist: artist) {
            return lines
        }
        return []
    }

    // MARK: - Parsing

    static func lines(from response: LRCLibResponse) -> [LyricLine] {
        if let synced = response.syncedLyrics {
            let parsed = parseLRC(synced)
            if !parsed.isEmpty {
                return parsed
            }
        }
        if let plain = response.plainLyrics {
            return plain
                .split(separator: "\n")
                .enumerated()
                .map { LyricLine(timestamp: Double($0.offset * 4), text: String($0.element)) }
                .filter { !$0.text.isEmpty }
        }
        return []
    }

    static func parseLRC(_ lrc: String) -> [LyricLine] {
        let pattern = #"\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var result: [LyricLine] = []
        for rawLine in lrc.split(separator: "\n") {
            let line = String(rawLine)
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = regex.firstMatch(in: line, range: range),
                  let minRange = Range(match.range(at: 1), in: line),
                  let secRange = Range(match.range(at: 2), in: line),
                  let msRange = Range(match.range(at: 3), in: line),
                  let textRange = Range(match.range(at: 4), in: line) else { continue }

            let minutes = Double(line[minRange]) ?? 0
            let seconds = Double(line[secRange]) ?? 0
            let fracRaw = String(line[msRange])
            let frac = (Double(fracRaw) ?? 0) / (fracRaw.count == 3 ? 1000.0 : 100.0)
            let text = line[textRange].trimmingCharacters(in: .whitespacesAndNewlines)

            if !text.isEmpty {
                result.append(LyricLine(timestamp: minutes * 60 + seconds + frac, text: text))
            }
        }
        return result.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - Helpers

    private static func endpointURL(track: String, artist: String) -> URL? {
        guard let t = track.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let a = artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "https://lrclib.net/api/get?track_name=\(t)&artist_name=\(a)")
    }

    private func cacheURL(track: String, artist: String) -> URL {
        let raw = "\(artist)|\(track)".lowercased()
        let alnum = CharacterSet.alphanumerics
        let normalized = String(raw.unicodeScalars.map { alnum.contains($0) ? Character(String($0)) : "_" })
        let key = String(normalized.prefix(96))
        return cacheDir.appendingPathComponent(key + ".json")
    }

    // MARK: - Local .lrc import (spec lyrics fallback #1)

    /// Persists user-imported LRC text for a track so it behaves exactly like
    /// a cached provider response from then on (works fully offline).
    func save(lrcText: String, track: String, artist: String) {
        let payload = LRCLibResponse(syncedLyrics: lrcText, plainLyrics: nil)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: cacheURL(track: track, artist: artist), options: .atomic)
    }

    /// Removes every cached/imported lyric file (Settings → Clear cache).
    func clearCache() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in items {
            try? fm.removeItem(at: url)
        }
    }
}
