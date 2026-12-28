import Foundation

struct LRCLibResponse: Codable {
    let syncedLyrics: String?
    let plainLyrics: String?
    // Present on /api/search results, absent on /api/get. Optional so both decode.
    // Present on /api/search results, absent on /api/get. Optional so both decode.
    // `var … = nil` keeps the memberwise init usable with 2 args (tests)
    // and with all 6 args (save()).
    var trackName: String? = nil
    var artistName: String? = nil
    var duration: Double? = nil
    var instrumental: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case syncedLyrics, plainLyrics, trackName, artistName, duration, instrumental
    }
}

enum LyricsFetchResult {
    /// Timed lines. `isPlain` = untimed lyrics at a rough reading pace.
    case lines([LyricLine], isPlain: Bool)
    case notFound
    case failed
}

/// Free lyrics only: LRCLIB (no key, no account) + on-device disk cache +
/// user-imported .lrc files. Matching tries, in order:
///  1. exact /api/get with the title/artist as reported
///  2. /api/get with a cleaned title (feat./remix/live/version suffixes stripped)
///  3. /api/search, scored by title/artist similarity + duration closeness
/// Synced lyrics always win; plain lyrics are the honest fallback.
final class LyricsService {
    private let cacheDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("LyricsCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    // MARK: - Public API

    func fetch(track: String, artist: String, duration: Double? = nil) async -> LyricsFetchResult {
        let url = cacheURL(track: track, artist: artist)

        // 1. Disk cache: instant, works offline, survives SideStore refresh.
        if let cached = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(LRCLibResponse.self, from: cached) {
            let result = Self.result(from: decoded)
            if case .lines = result { return result }
        }

        // 2. Exact, then cleaned-title lookups.
        var sawNetworkFailure = false
        for candidate in Self.titleCandidates(track) {
            switch await get(track: candidate, artist: artist) {
            case .found(let response):
                if let result = cacheAndReturn(response, at: url) { return result }
            case .notFound:
                continue
            case .failed:
                sawNetworkFailure = true
            }
        }

        // 3. Search fallback, scored.
        switch await search(track: track, artist: artist, duration: duration) {
        case .found(let response):
            if let result = cacheAndReturn(response, at: url) { return result }
            return .notFound
        case .notFound:
            return sawNetworkFailure ? .failed : .notFound
        case .failed:
            return .failed
        }
    }

    func fetchSyncedLyrics(track: String, artist: String) async -> [LyricLine] {
        if case .lines(let lines, _) = await fetch(track: track, artist: artist) {
            return lines
        }
        return []
    }

    // MARK: - LRCLIB calls

    private enum Lookup {
        case found(LRCLibResponse)
        case notFound
        case failed
    }

    private func get(track: String, artist: String) async -> Lookup {
        var components = URLComponents(string: "https://lrclib.net/api/get")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: track),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        guard let url = components?.url else { return .failed }
        switch await request(url, decode: LRCLibResponse.self) {
        case .success(let response): return .found(response)
        case .notFound: return .notFound
        case .failed: return .failed
        }
    }

    private func search(track: String, artist: String, duration: Double?) async -> Lookup {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: Self.cleanTitle(track)),
            URLQueryItem(name: "artist_name", value: Self.primaryArtist(artist)),
        ]
        guard let url = components?.url else { return .failed }
        let results: [LRCLibResponse]
        switch await request(url, decode: [LRCLibResponse].self) {
        case .success(let value): results = value
        case .notFound: return .notFound
        case .failed: return .failed
        }
        let scored = results
            .filter { $0.instrumental != true }
            .map { (response: $0, score: Self.score($0, track: track, artist: artist, duration: duration)) }
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
        guard let best = scored.first else { return .notFound }
        return .found(best.response)
    }

    private enum RequestResult<T> {
        case success(T)
        case notFound
        case failed
    }

    private func request<T: Decodable>(_ url: URL, decode type: T.Type) async -> RequestResult<T> {
        var req = URLRequest(url: url)
        req.setValue("AFTERGLOW (personal CarPlayLyrics build)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .failed }
            if http.statusCode == 404 { return .notFound }
            guard http.statusCode == 200 else { return .failed }
            return .success(try JSONDecoder().decode(T.self, from: data))
        } catch {
            return .failed
        }
    }

    private func cacheAndReturn(_ response: LRCLibResponse, at url: URL) -> LyricsFetchResult? {
        let result = Self.result(from: response)
        guard case .lines = result else { return nil }
        if let data = try? JSONEncoder().encode(response) {
            try? data.write(to: url, options: .atomic)
        }
        return result
    }

    static func result(from response: LRCLibResponse) -> LyricsFetchResult {
        if response.instrumental == true { return .notFound }
        if let synced = response.syncedLyrics {
            let parsed = parseLRC(synced)
            if !parsed.isEmpty { return .lines(parsed, isPlain: false) }
        }
        if let plain = response.plainLyrics {
            let lines = plain
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { LyricLine(timestamp: Double($0.offset * 4), text: $0.element, isPlain: true) }
            if !lines.isEmpty { return .lines(lines, isPlain: true) }
        }
        return .notFound
    }

    static func lines(from response: LRCLibResponse) -> [LyricLine] {
        if case .lines(let lines, _) = result(from: response) { return lines }
        return []
    }

    // MARK: - Title/artist matching

    /// "Song (feat. X) [Remix]" -> ["Song (feat. X) [Remix]", "Song"]
    static func titleCandidates(_ track: String) -> [String] {
        let cleaned = cleanTitle(track)
        return cleaned == track ? [track] : [track, cleaned]
    }

    static func cleanTitle(_ track: String) -> String {
        var title = track
        let suffixPatterns = [
            #"\s*[\(\[][^\)\]]*(feat\.?|ft\.?|remix|live|remaster(ed)?|version|edit|acoustic|sped up|slowed|explicit|clean|radio|single|deluxe|bonus)[^\)\]]*[\)\]]"#,
            #"\s*-\s*(remix|live|remaster(ed)?|radio edit|single version|acoustic|sped up|slowed).*+$"#,
            #"\s+(feat\.?|ft\.?)\s+.+$"#,
        ]
        for pattern in suffixPatterns {
            title = title.replacingOccurrences(
                of: pattern, with: "", options: [.regularExpression, .caseInsensitive]
            )
        }
        return title.trimmingCharacters(in: .whitespaces)
    }

    static func primaryArtist(_ artist: String) -> String {
        let separators = [" feat. ", " ft. ", " featuring ", " & ", ", ", " x ", " X "]
        var result = artist
        for sep in separators {
            if let range = result.range(of: sep, options: .caseInsensitive) {
                result = String(result[..<range.lowerBound])
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func normalized(_ s: String) -> String {
        s.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func score(
        _ candidate: LRCLibResponse, track: String, artist: String, duration: Double?
    ) -> Double {
        let wantTitle = normalized(cleanTitle(track))
        let gotTitle = normalized(cleanTitle(candidate.trackName ?? ""))
        let wantArtist = normalized(primaryArtist(artist))
        let gotArtist = normalized(primaryArtist(candidate.artistName ?? ""))
        guard !gotTitle.isEmpty else { return 0 }

        var score = 0.0
        if gotTitle == wantTitle { score += 50 }
        else if gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle) { score += 30 }
        else { return 0 }

        if gotArtist == wantArtist { score += 30 }
        else if gotArtist.contains(wantArtist) || wantArtist.contains(gotArtist) { score += 15 }

        if let duration, let candidateDuration = candidate.duration, candidateDuration > 0 {
            let delta = abs(duration - candidateDuration)
            if delta <= 2 { score += 20 }
            else if delta <= 5 { score += 10 }
            else if delta > 15 { score -= 20 }
        }
        if candidate.syncedLyrics != nil { score += 5 }
        return score
    }

    // MARK: - LRC parsing (line + enhanced word timing)

    /// Handles `[mm:ss.xx] text`, multiple timestamps per line, and
    /// enhanced `<mm:ss.xx>word` tags for word-by-word karaoke.
    static func parseLRC(_ lrc: String) -> [LyricLine] {
        var result: [LyricLine] = []
        for rawLine in lrc.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let stamps = timestamps(in: line, open: "[", close: "]")
            guard let first = stamps.first else { continue }

            var text = line
            for stamp in stamps {
                text = text.replacingOccurrences(of: stamp.raw, with: "")
            }

            let words = parseWords(in: text)
            let cleanText = words.isEmpty
                ? text.trimmingCharacters(in: .whitespaces)
                : words.map(\.text).joined(separator: " ")
            guard !cleanText.isEmpty else { continue }

            for stamp in stamps {
                result.append(
                    LyricLine(timestamp: stamp.time, text: cleanText, words: words)
                )
            }
        }
        return result.sorted { $0.timestamp < $1.timestamp }
    }

    private struct Stamp { let raw: String; let time: TimeInterval }

    private static func timestamps(in line: String, open: Character, close: Character) -> [Stamp] {
        var stamps: [Stamp] = []
        var search = line.startIndex
        while let openIdx = line[search...].firstIndex(of: open),
              let closeIdx = line[openIdx...].firstIndex(of: close) {
            let raw = String(line[openIdx...closeIdx])
            let inner = String(line[line.index(after: openIdx)..<closeIdx])
            if let time = parseTime(inner) {
                stamps.append(Stamp(raw: raw, time: time))
            }
            search = line.index(after: closeIdx)
            if search >= line.endIndex { break }
        }
        return stamps
    }

    private static func parseWords(in text: String) -> [LyricWord] {
        let stamps = timestamps(in: text, open: "<", close: ">")
        guard stamps.count >= 2 else { return [] }
        var words: [LyricWord] = []
        for (index, stamp) in stamps.enumerated() {
            guard let stampRange = text.range(of: stamp.raw) else { continue }
            let start = stampRange.upperBound
            let end: String.Index
            if index + 1 < stamps.count,
               let nextRange = text.range(of: stamps[index + 1].raw, range: start..<text.endIndex) {
                end = nextRange.lowerBound
            } else {
                end = text.endIndex
            }
            let word = String(text[start..<end]).trimmingCharacters(in: .whitespaces)
            if !word.isEmpty {
                words.append(LyricWord(timestamp: stamp.time, text: word))
            }
        }
        return words.sorted { $0.timestamp < $1.timestamp }
    }

    private static func parseTime(_ inner: String) -> TimeInterval? {
        let parts = inner.split(separator: ":")
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1]),
              minutes >= 0, seconds >= 0, seconds < 60 else { return nil }
        return minutes * 60 + seconds
    }

    // MARK: - Cache helpers

    private func cacheURL(track: String, artist: String) -> URL {
        let raw = "\(artist)|\(track)".lowercased()
        let alnum = CharacterSet.alphanumerics
        let normalized = String(raw.unicodeScalars.map { alnum.contains($0) ? Character(String($0)) : "_" })
        return cacheDir.appendingPathComponent(String(normalized.prefix(96)) + ".json")
    }

    func save(lrcText: String, track: String, artist: String) {
        let payload = LRCLibResponse(
            syncedLyrics: lrcText, plainLyrics: nil,
            trackName: track, artistName: artist, duration: nil, instrumental: false
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: cacheURL(track: track, artist: artist), options: .atomic)
    }

    func clearCache() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else { return }
        for url in items { try? fm.removeItem(at: url) }
    }
}
