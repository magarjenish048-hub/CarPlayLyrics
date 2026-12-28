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
    @Published var hasWordTiming: Bool = false

    @Published var showUpcomingLine = true {
        didSet {
            sharedDefaults?.set(showUpcomingLine, forKey: "widgetShowUpcoming")
            pushWidgetSnapshot(playhead: lastElapsed + offset)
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
    private var currentTickInterval: TimeInterval = 0
    private var activity: Activity<LyricsActivityAttributes>?
    private var lastLoadedKey: String = ""
    private var lastSpotifyPoll: Date = .distantPast
    private var lastElapsed: TimeInterval = 0
    private var lastSampleDate: Date = .distantPast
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
    }

    // MARK: - Sync lifecycle

    func startSync() {
        isSyncing = true
        restartTimer(interval: tickInterval(forPlaying: true))
        Task { await tick() }
    }

    func stopSync() {
        isSyncing = false
        isPlayingNow = false
        timer?.invalidate()
        timer = nil
        currentTickInterval = 0
        pushWidgetSnapshot(playhead: lastElapsed + offset)
        Task {
            await activity?.end(dismissalPolicy: .immediate)
            activity = nil
            lastActivitySignature = ""
        }
    }

    /// Battery: fast only while playing with timed lyrics; slow when
    /// paused/plain; slowest when nothing is detected.
    private func tickInterval(forPlaying playing: Bool) -> TimeInterval {
        if playing && lyricState == .ready { return hasWordTiming && wordKaraokeEnabled ? 0.25 : 0.4 }
        if playing { return 1.0 }
        return 2.5
    }

    private func restartTimer(interval: TimeInterval) {
        guard abs(interval - currentTickInterval) > 0.01 else { return }
        currentTickInterval = interval
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        timer?.tolerance = interval * 0.2
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            guard isSyncing else { return }
            currentTickInterval = 0
            restartTimer(interval: tickInterval(forPlaying: lastIsPlaying))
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
                    self.currentTickInterval = 0
                    self.restartTimer(interval: self.tickInterval(forPlaying: self.lastIsPlaying))
                    await self.tick()
                }
            }
            screenObservers.append(observer)
        }
    }

    func handleDeepLink(_ url: URL) {
        // carplaylyrics://lyrics (Live Activity tap), ://driving, ://now
        switch url.host?.lowercased() {
        case "lyrics": requestedTab = 1
        case "driving": drivingMode = true
        case "now": requestedTab = 0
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
        await loadLyrics(for: title, artist: artist)
        recordPlayed(title: title, artist: artist)
        applyLines(elapsed: lastElapsed, isPlaying: true)
    }

    func retryLyrics() {
        let parts = lastLoadedKey.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return }
        let title = parts.count >= 3 ? String(parts[1]) : String(parts[0])
        let artist = parts.count >= 3 ? String(parts[2]) : String(parts[1])
        Task {
            await loadLyrics(for: title, artist: artist)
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

    private func tick(refreshTracks: Bool = true) async {
        var title: String?
        var artist: String?
        var position: Double = 0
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
        } else if spotify.isConnected {
            if Date().timeIntervalSince(lastSpotifyPoll) >= 2.0 {
                lastSpotifyPoll = Date()
                if let snap = await spotify.currentlyPlaying() {
                    lastElapsed = snap.elapsed
                    lastSampleDate = Date()
                    lastIsPlaying = snap.isPlaying
                    lastSpotifyArtURL = snap.artworkURL
                    title = snap.track
                    artist = snap.artist
                    position = snap.elapsed
                    playing = snap.isPlaying
                    usedSource = .spotify
                }
            }
            if title == nil, source == .spotify, lastIsPlaying {
                title = currentTrack
                artist = currentArtist
                position = lastElapsed + Date().timeIntervalSince(lastSpotifyPoll)
                playing = true
                usedSource = .spotify
            }
        }

        if title == nil, let item {
            title = item.title ?? "Unknown"
            artist = item.artist ?? ""
            position = musicPlayer.currentPlaybackTime
            trackDuration = item.playbackDuration
            playing = musicPlayer.playbackState == .playing
            usedSource = .appleMusic
        }

        guard let title else {
            lastIsPlaying = false
            isPlayingNow = false
            restartTimer(interval: tickInterval(forPlaying: false))
            return
        }

        // Seek/skip recovery: position jumped, trust the new position now.
        let seeked = LyricsSyncEngine.isSeek(
            previousPosition: lastElapsed,
            previousSampleDate: lastSampleDate,
            newPosition: position,
            wasPlaying: lastIsPlaying
        )
        _ = seeked // applyLines below already re-resolves from position

        lastElapsed = position
        lastSampleDate = Date()
        lastIsPlaying = playing
        elapsed = position
        if trackDuration > 0 { duration = trackDuration }
        progress = duration > 0 ? min(1, max(0, position / duration)) : -1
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

        applyLines(elapsed: position, isPlaying: playing)
        restartTimer(interval: tickInterval(forPlaying: playing))
    }

    private func loadLyrics(for title: String, artist: String, duration: Double? = nil) async {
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

        let result = await lyricsService.fetch(track: title, artist: artist, duration: duration)
        guard requestID == lyricRequestID else { return }
        switch result {
        case .lines(let fetched, let isPlain):
            lines = fetched
            lyricState = isPlain ? .plain : .ready
            if fetched.isEmpty {
                lyricState = .instrumental
                currentLine = "♪ Instrumental / No synced lyrics"
            }
        case .notFound:
            lines = []
            lyricState = .instrumental
            currentLine = "♪ Instrumental / No synced lyrics"
            nextLine = ""
        case .failed:
            lines = []
            lyricState = .error("Couldn't load lyrics. Check your connection.")
            currentLine = "Lyrics unavailable"
            nextLine = ""
        }
        hasWordTiming = lines.contains { !$0.words.isEmpty }
    }

    private func applyLines(elapsed position: TimeInterval, isPlaying: Bool) {
        isPlayingNow = isPlaying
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
        pushWidgetSnapshot(playhead: position + offset)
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
        WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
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

    private func pushWidgetSnapshot(playhead: Double) {
        let signature = "\(currentTrack)|\(isPlayingNow)|\(lines.count)|\(offset)"
        let needsReload = signature != lastWidgetSignature
        lastWidgetSignature = signature
        let snapshot = LyricsWidgetSnapshot(
            trackTitle: currentTrack,
            artistName: currentArtist,
            currentLine: currentLine,
            nextLine: nextLine,
            isPlaying: isPlayingNow,
            playheadAtWrite: playhead,
            writtenAt: Date(),
            lines: lines.map { TimedLine(t: $0.timestamp, s: $0.text) }
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        sharedDefaults?.set(data, forKey: "lyricsSnapshot")
        if needsReload {
            WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
        }
    }

    private func updateOrStartLiveActivity(isPlaying: Bool) {
        guard isSyncing else { return }
        // Throttle: only push when line/state changes or progress moves
        // a visible bucket. Saves battery and ActivityKit budget.
        let progressBucket = progress < 0 ? -1 : Int(progress * 50)
        let signature = "\(currentTrack)|\(currentLine)|\(nextLine)|\(isPlaying)|\(progressBucket)|\(lyricState == .plain)"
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
