import Foundation
import MediaPlayer
import ActivityKit
import WidgetKit
import SwiftUI
import UIKit

enum AudioSource: String {
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
    case manual = "Manual"
}

enum LyricState: Equatable {
    case idle
    case loading
    case ready
    /// Untimed lyrics shown at a rough pace, labelled honestly in UI.
    case plain
    case instrumental
    case error(String)
}

/// AFTERGLOW v2 manager. All v1 public API preserved; additions are
/// per-song remembered offset, adaptive polling (battery), seek/skip
/// recovery, word-by-word state, progress, recently played/favourites,
/// driving mode + onboarding flags, and Live Activity update throttling.
@MainActor
final class NowPlayingManager: ObservableObject {
    @Published var currentTrack: String = "No Song Playing"
    @Published var currentArtist: String = ""
    @Published var currentLine: String = "Tap Start Sync to begin"
    @Published var nextLine: String = ""
    @Published var previousLine: String = ""
    @Published var isSyncing: Bool = false
    @Published var lyricState: LyricState = .idle
    /// True when the current lyrics were picked by scored search (metadata
    /// match) rather than an exact title/artist lookup — the UI shows this
    /// as "Approx" instead of pretending the match is certain.
    @Published var matchIsApproximate: Bool = false
    @Published var source: AudioSource = .manual
    @Published var offset: Double = 0.0
    @Published var isPlayingNow: Bool = false
    @Published var spotifyConnected: Bool = SpotifyService.shared.isConnected
    @Published var artworkData: Data?
    @Published var ambientHex: String = "#F59E0B"

    // v2 published state
    @Published var currentWords: [LyricWord] = []
    @Published var activeWordIndex: Int?
    @Published var progress: Double = -1          // 0...1, -1 unknown
    @Published var elapsed: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var recentlyPlayed: [TrackRef] = []
    @Published var favourites: [TrackRef] = []
    @Published var drivingMode: Bool = false
    @Published var requestedTab: Int?              // deep link: carplaylyrics://lyrics
    /// Manual Lookup card expanded state, shared so the Now Playing error
    /// state can offer "Manual Lookup" and land the user on the Lyrics tab
    /// with the card already open (spec 6.5).
    @Published var manualLookupExpanded = false
    @Published var hasWordTiming: Bool = false

    @Published var showUpcomingLine = true {
        didSet {
            sharedDefaults?.set(showUpcomingLine, forKey: "widgetShowUpcoming")
            pushWidgetSnapshot()
        }
    }
    @Published var wordKaraokeEnabled: Bool {
        didSet { UserDefaults.standard.set(wordKaraokeEnabled, forKey: "wordKaraokeEnabled") }
    }
    @Published var rememberOffsetPerSong: Bool {
        didSet { UserDefaults.standard.set(rememberOffsetPerSong, forKey: "rememberOffsetPerSong") }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") }
    }

    private let lyricsService = LyricsService()
    private let musicPlayer = MPMusicPlayerController.systemMusicPlayer
    private let spotify = SpotifyService.shared
    private var lines: [LyricLine] = []
    private var timer: Timer?
    // Monotonic playback anchor: while playing, position is always
    // anchorPos + (systemUptime - anchorUptime); while paused the anchor
    // is frozen. Ticks only wake the UI — the line resolves from the
    // anchor, so lock screen / Maps / timer coalescing cannot cause drift.
    private var anchorPos: TimeInterval = 0
    private var anchorUptime: TimeInterval = 0
    private var anchorPlaying = false
    /// Lyric-time of the next line/word event; drives adaptive wake scheduling.
    private var nextEventAt: TimeInterval?
    /// One tick at a time: a request during a long fetch is replayed once.
    private var tickInFlight = false
    private var tickPending = false
    private var activity: Activity<LyricsActivityAttributes>?
    private var lastLoadedKey: String = ""
    private var lastSpotifyPoll: Date = .distantPast
    private var lastElapsed: TimeInterval = 0
    private var lastIsPlaying = false
    private var lastSpotifyArtURL: String?
    private var lyricRequestID = 0
    private var artworkSignature = ""
    private var lastActivitySignature = ""
    private var screenObservers: [NSObjectProtocol] = []

    private let appGroupID = "group.com.personal.carplaylyrics"
    private let sharedDefaults = UserDefaults(suiteName: "group.com.personal.carplaylyrics")
    private var lastWidgetSignature = ""

    private let libraryURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LyricsLibrary.json")
    @Published private(set) var localLyrics: [String: String] = [:]

    init() {
        let defaults = UserDefaults.standard
        wordKaraokeEnabled = defaults.object(forKey: "wordKaraokeEnabled") as? Bool ?? true
        rememberOffsetPerSong = defaults.object(forKey: "rememberOffsetPerSong") as? Bool ?? true
        hasCompletedOnboarding = defaults.bool(forKey: "hasCompletedOnboarding")
        offset = defaults.double(forKey: "globalOffset")
        loadHistory()
        loadLocalLibrary()
        observeScreens()
        observePlaybackNotifications()
    }

    // MARK: - Sync lifecycle
    //
    // PERFORMANCE INVARIANTS (Phase 4 audit — keep these true):
    //  * Exactly ONE Timer exists in the app: the one-shot `scheduleWake`
    //    below (`repeats: false`). Nothing repeats on its own; while a
    //    track is paused `nextWakeInterval` returns nil and the wake is
    //    cancelled — zero timer activity during pause.
    //  * Wake cadence: just before the next lyric event (min 0.1s, capped
    //    at 1.0s mid-line), plus a 2.5s probe only while no track has
    //    been seen yet (Start Sync waiting state).
    //  * No per-tick disk writes or network: widget snapshot writes are
    //    signature-batched, the Live Activity updates only on line change
    //    / play-pause / toggle, lyrics fetch happens only when the track
    //    key changes (or a manual retry/import).
    //  * Spotify's web API is polled at most once per 2s AND only while
    //    playing; between polls position extrapolates monotonically from
    //    the anchor. Artwork is downscaled to 256x256 JPEG before storage.
    //  * Bounded caches: lyrics disk cache capped at 200 entries / 10MB
    //    (oldest evicted first), negative cache holds only 7-day TTLs.

    func startSync() {
        isSyncing = true
        Task { await tick() }
    }

    func stopSync() {
        isSyncing = false
        isPlayingNow = false
        tickPending = false
        stopWake()
        pushWidgetSnapshot()
        Task {
            await activity?.end(dismissalPolicy: .immediate)
            activity = nil
            lastActivitySignature = ""
        }
    }

    /// Battery: a one-shot wake chained from the previous tick, scheduled
    /// to land just before the next lyric event (`nextWakeInterval`).
    /// Nothing repeats on its own and nothing runs while paused.
    private func scheduleWake(after interval: TimeInterval) {
        timer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        t.tolerance = min(0.1, interval * 0.2)
        timer = t
    }

    private func stopWake() {
        timer?.invalidate()
        timer = nil
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            guard isSyncing else { return }
            // Immediate re-sync from the anchor; the tick re-schedules
            // the next wake itself (nil while paused).
            Task { await tick() }
        case .background, .inactive:
            break
        @unknown default:
            break
        }
    }

    /// CarPlay connect/disconnect surfaces as an external screen change.
    /// Either way: re-sample immediately instead of showing a stale line.
    private func observeScreens() {
        let center = NotificationCenter.default
        for name in [UIScreen.didConnectNotification, UIScreen.didDisconnectNotification] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isSyncing else { return }
                    await self.tick()
                }
            }
            screenObservers.append(observer)
        }
    }

    /// Pause/resume/track changes wake the tick as events instead of a
    /// polling timer, so NO timer runs while playback is paused (battery).
    /// Apple Music and the system Now Playing surface post these; Spotify
    /// resume is picked up on the next scene/screen event (documented
    /// honest limit — polling stays stopped while paused per spec).
    private func observePlaybackNotifications() {
        musicPlayer.beginGeneratingPlaybackNotifications()
        let center = NotificationCenter.default
        for name in [
            Notification.Name("MPMusicPlayerControllerPlaybackStateDidChangeNotification"),
            Notification.Name("MPMusicPlayerControllerNowPlayingItemDidChangeNotification"),
        ] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isSyncing else { return }
                    await self.tick()
                }
            }
            screenObservers.append(observer)
        }
    }

    func handleDeepLink(_ url: URL) {
        // carplaylyrics://current (Verse Current widget), ://lyrics
        // (Verse Next widget / Live Activity tap), ://driving, ://now
        switch url.host?.lowercased() {
        case "lyrics": requestedTab = 1
        case "driving": drivingMode = true
        case "current", "now": requestedTab = 0
        default: break
        }
    }

    // MARK: - Offset (global + remembered per song)

    private var offsetKey: String { Self.libraryKey(title: currentTrack, artist: currentArtist) }

    func setOffset(_ value: Double) {
        offset = min(2.0, max(-2.0, value))
        if rememberOffsetPerSong, currentTrack != "No Song Playing" {
            var stored = UserDefaults.standard.dictionary(forKey: "songOffsets") as? [String: Double] ?? [:]
            stored[offsetKey] = offset
            UserDefaults.standard.set(stored, forKey: "songOffsets")
        } else {
            UserDefaults.standard.set(offset, forKey: "globalOffset")
        }
        applyLines(elapsed: lastElapsed, isPlaying: lastIsPlaying)
    }

    func nudgeOffset(_ delta: Double) { setOffset(offset + delta) }
    func resetOffset() { setOffset(0) }

    private func applyRememberedOffset() {
        guard rememberOffsetPerSong else {
            offset = UserDefaults.standard.double(forKey: "globalOffset")
            return
        }
        let stored = UserDefaults.standard.dictionary(forKey: "songOffsets") as? [String: Double] ?? [:]
        offset = stored[offsetKey] ?? UserDefaults.standard.double(forKey: "globalOffset")
    }

    // MARK: - Favourites / history

    var isCurrentFavourite: Bool {
        favourites.contains { $0.key == offsetKey }
    }

    func toggleFavourite() {
        guard currentTrack != "No Song Playing" else { return }
        if isCurrentFavourite {
            favourites.removeAll { $0.key == offsetKey }
        } else {
            favourites.insert(
                TrackRef(title: currentTrack, artist: currentArtist, lastPlayed: Date()), at: 0
            )
        }
        saveHistory()
    }

    private func recordPlayed(title: String, artist: String) {
        let ref = TrackRef(title: title, artist: artist, lastPlayed: Date())
        recentlyPlayed.removeAll { $0.key == ref.key }
        recentlyPlayed.insert(ref, at: 0)
        recentlyPlayed = Array(recentlyPlayed.prefix(30))
        saveHistory()
    }

    private func loadHistory() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "recentlyPlayed"),
           let decoded = try? JSONDecoder().decode([TrackRef].self, from: data) {
            recentlyPlayed = decoded
        }
        if let data = defaults.data(forKey: "favourites"),
           let decoded = try? JSONDecoder().decode([TrackRef].self, from: data) {
            favourites = decoded
        }
    }

    private func saveHistory() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(recentlyPlayed) {
            defaults.set(data, forKey: "recentlyPlayed")
        }
        if let data = try? JSONEncoder().encode(favourites) {
            defaults.set(data, forKey: "favourites")
        }
    }

    // MARK: - Manual / library

    func playLibraryItem(_ item: MPMediaItem) {
        musicPlayer.setQueue(with: MPMediaItemCollection(items: [item]))
        musicPlayer.play()
        lastLoadedKey = ""
        lastSpotifyPoll = .distantPast
        if !isSyncing { startSync() } else { Task { await tick() } }
    }

    func loadCustomTrack(title: String, artist: String) async {
        currentTrack = title
        currentArtist = artist
        source = .manual
        lastLoadedKey = "manual|\(title)|\(artist)"
        applyRememberedOffset()
        // Manual lookup always bypasses the 7-day negative cache.
        await loadLyrics(for: title, artist: artist, bypassNegativeCache: true)
        recordPlayed(title: title, artist: artist)
        applyLines(elapsed: lastElapsed, isPlaying: true)
    }

    func retryLyrics() {
        let parts = lastLoadedKey.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return }
        let title = parts.count >= 3 ? String(parts[1]) : String(parts[0])
        let artist = parts.count >= 3 ? String(parts[2]) : String(parts[1])
        Task {
            // Manual retry always bypasses the 7-day negative cache.
            await loadLyrics(for: title, artist: artist, bypassNegativeCache: true)
            applyLines(elapsed: lastElapsed, isPlaying: lastIsPlaying)
        }
    }

    func connectSpotify() async {
        let ok = await spotify.connect()
        spotifyConnected = ok
        if ok, isSyncing { Task { await tick() } }
    }

    func disconnectSpotify() {
        spotify.disconnect()
        spotifyConnected = false
    }

    // MARK: - Main tick

    /// Single-flight wrapper: events arriving during a long fetch are
    /// replayed once the current pass finishes (no lost resume/track
    /// events, no overlapping wake chains).
    private func tick(refreshTracks: Bool = true) async {
        guard isSyncing else { stopWake(); return }
        if tickInFlight { tickPending = true; return }
        tickInFlight = true
        await performTick(refreshTracks: refreshTracks)
        tickInFlight = false
        if tickPending {
            tickPending = false
            await tick(refreshTracks: refreshTracks)
        }
    }

    private func performTick(refreshTracks: Bool = true) async {
        var title: String?
        var artist: String?
        var position: Double = 0
        /// True when `position` was freshly reported by the source this tick.
        var didSample = false
        var playing = false
        var usedSource: AudioSource = source
        var trackDuration: Double = 0

        let item = musicPlayer.nowPlayingItem
        if let item, musicPlayer.playbackState == .playing {
            title = item.title ?? "Unknown"
            artist = item.artist ?? ""
            position = musicPlayer.currentPlaybackTime
            trackDuration = item.playbackDuration
            playing = true
            usedSource = .appleMusic
            didSample = true
        } else if spotify.isConnected {
            if Date().timeIntervalSince(lastSpotifyPoll) >= 2.0 {
                lastSpotifyPoll = Date()
                if let snap = await spotify.currentlyPlaying() {
                    lastElapsed = snap.elapsed
                    lastIsPlaying = snap.isPlaying
                    lastSpotifyArtURL = snap.artworkURL
                    title = snap.track
                    artist = snap.artist
                    position = snap.elapsed
                    playing = snap.isPlaying
                    usedSource = .spotify
                    didSample = true
                }
            }
            if title == nil, source == .spotify, lastIsPlaying {
                title = currentTrack
                artist = currentArtist
                playing = true
                usedSource = .spotify
                // No fresh sample: position comes from the anchor below.
            }
        }

        if title == nil, let item {
            title = item.title ?? "Unknown"
            artist = item.artist ?? ""
            position = musicPlayer.currentPlaybackTime
            trackDuration = item.playbackDuration
            playing = musicPlayer.playbackState == .playing
            usedSource = .appleMusic
            didSample = true
        }

        guard let title else {
            lastIsPlaying = false
            isPlayingNow = false
            if currentTrack == "No Song Playing" {
                // Waiting for a track: slow probe (playback notifications
                // and scene/screen events also wake us).
                scheduleWake(after: 2.5)
            } else {
                // Track loaded but nothing to sample and not playing:
                // NO timer while paused.
                stopWake()
            }
            return
        }

        // Monotonic anchor: predict position from the last fresh sample
        // plus elapsed monotonic time (frozen while paused), then fold in
        // the fresh report if there is one.
        let uptime = ProcessInfo.processInfo.systemUptime
        let predicted = anchorPlaying ? anchorPos + (uptime - anchorUptime) : anchorPos
        let resolved: TimeInterval
        if didSample {
            let kind = LyricsSyncEngine.classifySample(
                reported: position,
                predicted: predicted,
                wasPlaying: lastIsPlaying,
                isPlaying: playing
            )
            #if DEBUG
            let delta = position - predicted
            switch kind {
            case .seek:
                print("[Verse] seek \(String(format: "%.1f", delta))s from anchor — snapped")
            case .drift:
                print("[Verse] drift \(String(format: "%.2f", delta))s — re-anchored silently")
            case .reanchor:
                print("[Verse] anchor \(String(format: "%.1f", position))s (\(playing ? "playing" : "paused"))")
            }
            #endif
            // Every kind re-anchors to the reported position here: a seek
            // snaps and drift corrects silently in this same update — the
            // line below resolves from `resolved`, so there is never an
            // extra hop and never an oscillation between two lines.
            anchorPos = position
            anchorUptime = uptime
            anchorPlaying = playing
            resolved = position
            // A seek moves where the timeline must resume: force the next
            // snapshot write so BOTH widgets re-plan their entries from the
            // new anchor — even when the visible line did not change (a
            // seek inside the same line would otherwise keep the old entry
            // dates). Spec 3: seek => regenerate + reload both kinds.
            if kind == .seek { lastWidgetSignature = "" }
        } else {
            // Between Spotify polls: monotonic extrapolation; stays frozen
            // automatically while the anchor is paused.
            resolved = predicted
        }

        lastElapsed = resolved
        lastIsPlaying = playing
        elapsed = resolved
        if trackDuration > 0 { duration = trackDuration }
        progress = duration > 0 ? min(1, max(0, resolved / duration)) : -1
        source = usedSource

        let trackKey = "\(title)|\(artist ?? "")"
        if refreshTracks, trackKey != lastLoadedKey {
            lastLoadedKey = trackKey
            currentTrack = title
            currentArtist = artist ?? ""
            artworkSignature = ""
            applyRememberedOffset()
            recordPlayed(title: title, artist: artist ?? "")
            await loadLyrics(for: title, artist: artist ?? "", duration: duration > 0 ? duration : nil)
            await refreshArtwork()
        }

        applyLines(elapsed: resolved, isPlaying: playing)

        // Adaptive wake: land just before the next lyric event (line or
        // karaoke word), slow mid-line, and NO timer at all when paused.
        if let next = LyricsSyncEngine.nextWakeInterval(
            playing: playing,
            hasTrack: true,
            position: resolved + offset,
            nextEventAt: nextEventAt
        ) {
            scheduleWake(after: next)
        } else {
            stopWake()
        }
    }

    private func loadLyrics(
        for title: String, artist: String, duration: Double? = nil,
        bypassNegativeCache: Bool = false
    ) async {
        lyricRequestID += 1
        let requestID = lyricRequestID
        lyricState = .loading
        currentLine = "Fetching synced lyrics..."
        nextLine = ""
        previousLine = ""
        currentWords = []
        activeWordIndex = nil

        if localLyrics.isEmpty { loadLocalLibrary() }
        let key = Self.libraryKey(title: title, artist: artist)
        if let lrc = localLyrics[key] {
            let parsed = LyricsService.parseLRC(lrc)
            guard requestID == lyricRequestID else { return }
            if parsed.isEmpty {
                lines = []
                lyricState = .instrumental
                currentLine = "♪ Imported file has no timestamps"
            } else {
                lines = parsed
                lyricState = .ready
            }
            hasWordTiming = lines.contains { !$0.words.isEmpty }
            return
        }

        let result = await lyricsService.fetch(
            track: title, artist: artist, duration: duration,
            bypassNegativeCache: bypassNegativeCache
        )
        guard requestID == lyricRequestID else { return }
        switch result {
        case .lines(let fetched, let isPlain, let isApproximate):
            lines = fetched
            lyricState = isPlain ? .plain : .ready
            matchIsApproximate = isApproximate
            if fetched.isEmpty {
                lyricState = .instrumental
                currentLine = "♪ Instrumental / No synced lyrics"
            }
        case .notFound:
            lines = []
            matchIsApproximate = false
            lyricState = .instrumental
            currentLine = "♪ Instrumental / No synced lyrics"
            nextLine = ""
        case .failed:
            lines = []
            matchIsApproximate = false
            lyricState = .error("Couldn't load lyrics. Check your connection.")
            currentLine = "Lyrics unavailable"
            nextLine = ""
        }
        hasWordTiming = lines.contains { !$0.words.isEmpty }
    }

    private func applyLines(elapsed position: TimeInterval, isPlaying: Bool) {
        isPlayingNow = isPlaying
        nextEventAt = nil
        let snap = LyricsSyncEngine.snapshot(lines: lines, position: position, offset: offset)
        if snap.hasLines {
            lines = snap.lines
            currentLine = snap.currentText
            nextLine = snap.nextText
            previousLine = snap.previousText
            if let index = snap.currentIndex, snap.lines.indices.contains(index) {
                currentWords = wordKaraokeEnabled ? snap.lines[index].words : []
            } else {
                currentWords = []
            }
            activeWordIndex = wordKaraokeEnabled ? snap.activeWordIndex : nil

            // Next lyric event (line boundary or karaoke word) — the wake
            // schedule lands just before it instead of polling blind.
            let effective = position + offset
            var next: TimeInterval?
            if let index = snap.currentIndex, snap.lines.indices.contains(index) {
                let line = snap.lines[index]
                if wordKaraokeEnabled, let w = snap.activeWordIndex,
                   line.words.indices.contains(w + 1) {
                    next = line.words[w + 1].timestamp
                }
                if index + 1 < snap.lines.count {
                    let t = snap.lines[index + 1].timestamp
                    next = next.map { min($0, t) } ?? t
                }
            } else {
                next = snap.lines.first?.timestamp
            }
            nextEventAt = next.map { max($0, effective) }
        } else if case .error = lyricState {
            currentWords = []
            activeWordIndex = nil
        } else if lyricState != .loading {
            currentLine = "♪ Instrumental / No synced lyrics"
            nextLine = ""
            previousLine = ""
            currentWords = []
            activeWordIndex = nil
        }

        updateOrStartLiveActivity(isPlaying: isPlaying)
        pushWidgetSnapshot()
    }

    // MARK: - Artwork

    private func refreshArtwork() async {
        var image: UIImage?
        if source == .appleMusic, let item = musicPlayer.nowPlayingItem, let art = item.artwork {
            image = art.image(at: CGSize(width: 400, height: 400))
        } else if source == .spotify,
                  let urlString = lastSpotifyArtURL,
                  let url = URL(string: urlString),
                  let (data, _) = try? await URLSession.shared.data(from: url) {
            image = UIImage(data: data)
        }
        guard let image else {
            artworkData = nil
            return
        }
        let sig = "\(currentTrack)|\(currentArtist)"
        guard sig != artworkSignature else { return }
        artworkSignature = sig

        let square = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { _ in
            // Aspect-fill crop into the square.
            let scale = max(256 / image.size.width, 256 / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(
                x: (256 - size.width) / 2, y: (256 - size.height) / 2,
                width: size.width, height: size.height
            ))
        }
        guard let jpeg = square.jpegData(compressionQuality: 0.72) else { return }
        artworkData = jpeg
        ambientHex = Self.averageHex(of: square)
        sharedDefaults?.set(jpeg, forKey: "lyricsArtwork")
        reloadWidgetTimelines(reason: "artwork")
    }

    private static func averageHex(of image: UIImage) -> String {
        guard let cg = image.cgImage else { return "#F59E0B" }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(
            data: &pixel, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return "#F59E0B" }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let luminance = 0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])
        if luminance < 30 || luminance > 235 { return "#F59E0B" }
        return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
    }

    // MARK: - Local .lrc library

    static func libraryKey(title: String, artist: String) -> String {
        "\(artist.lowercased().trimmingCharacters(in: .whitespaces))|\(title.lowercased().trimmingCharacters(in: .whitespaces))"
    }

    private func loadLocalLibrary() {
        guard let data = try? Data(contentsOf: libraryURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        localLyrics = dict
    }

    private func saveLocalLibrary() {
        guard let data = try? JSONEncoder().encode(localLyrics) else { return }
        try? data.write(to: libraryURL, options: .atomic)
    }

    @discardableResult
    func importLocalLRC(text: String, track: String, artist: String) -> Int {
        if localLyrics.isEmpty { loadLocalLibrary() }
        localLyrics[Self.libraryKey(title: track, artist: artist)] = text
        saveLocalLibrary()
        let count = LyricsService.parseLRC(text).count
        if currentTrack == track {
            Task {
                await loadLyrics(for: track, artist: currentArtist)
                applyLines(elapsed: lastElapsed, isPlaying: lastIsPlaying)
            }
        }
        return count
    }

    func clearLyricsCache() {
        lyricsService.clearCache()
        localLyrics = [:]
        saveLocalLibrary()
    }

    // MARK: - Widget + Live Activity

    private func pushWidgetSnapshot() {
        // Batched: write + reload only when widget-visible state actually
        // changed (WidgetKit reload budget). Between writes the widgets
        // extrapolate the playhead from the monotonic anchor recorded
        // here, so line advances land on time without per-tick disk
        // writes. The fingerprint makes re-fetched lyrics for the same
        // track propagate too. A seek clears `lastWidgetSignature` first
        // (see performTick) so both widgets re-plan from the new anchor
        // even when the visible line did not change (spec 3).
        var fingerprint = 0
        for line in lines { fingerprint = fingerprint &* 31 &+ line.timestamp.hashValue &+ line.text.hashValue }
        let signature = "\(currentTrack)|\(currentArtist)|\(isPlayingNow)|\(lines.count)|\(fingerprint)|\(currentLine)|\(nextLine)|\(offset)"
        guard signature != lastWidgetSignature else { return }
        lastWidgetSignature = signature

        // Schema v2: monotonic anchor (uptime + offset-applied playhead)
        // so the widgets keep advancing correctly while the phone is
        // locked, plus line ends and the plain-lyrics flag (spec 1).
        // NOTE: the anchor is written even when `anchorUptime` is still 0
        // (no sample yet) — the planner falls back to wall-clock there.
        let snapshot = LyricsWidgetSnapshot(
            trackID: Self.libraryKey(title: currentTrack, artist: currentArtist),
            trackTitle: currentTrack,
            artistName: currentArtist,
            anchorUptime: anchorUptime,
            anchorPos: anchorPos + offset,
            isPlaying: isPlayingNow,
            writtenAt: Date(),
            currentLine: currentLine,
            nextLine: nextLine,
            isPlainLyrics: lyricState == .plain,
            lines: lines.enumerated().map { index, line in
                TimedLine(
                    t: line.timestamp,
                    s: line.text,
                    e: index + 1 < lines.count ? lines[index + 1].timestamp : nil
                )
            }
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        sharedDefaults?.set(data, forKey: "lyricsSnapshot")
        reloadWidgetTimelines(reason: "snapshot")
    }

    /// Reload BOTH widget kinds so "Verse Current" and "Verse Next" always
    /// move together (spec 1: simultaneous, different lines).
    private func reloadWidgetTimelines(reason: String) {
        #if DEBUG
        print("[Verse] widget reload (\(reason))")
        #endif
        for kind in VerseWidgetKind.all {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    private func updateOrStartLiveActivity(isPlaying: Bool) {
        guard isSyncing else { return }
        // Throttle: push ONLY when the line changes or play/pause flips —
        // never on a timer or a progress bucket (ActivityKit + battery).
        let signature = "\(currentTrack)|\(currentLine)|\(nextLine)|\(isPlaying)|\(showUpcomingLine)|\(lyricState == .plain)"
        guard signature != lastActivitySignature else { return }
        lastActivitySignature = signature

        let state = LyricsActivityAttributes.ContentState(
            currentLine: currentLine,
            nextLine: showUpcomingLine ? nextLine : "",
            isPlaying: isPlaying,
            progress: progress,
            isPlainLyrics: lyricState == .plain
        )
        if let existing = activity {
            Task {
                await existing.update(
                    ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
                )
            }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            let attributes = LyricsActivityAttributes(
                trackTitle: currentTrack,
                artistName: currentArtist
            )
            activity = try? Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(120)),
                pushType: nil
            )
        }
    }
}
