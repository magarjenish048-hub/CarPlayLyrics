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
    case instrumental
    case error(String)
}

@MainActor
final class NowPlayingManager: ObservableObject {
    @Published var currentTrack: String = "No Song Playing"
    @Published var currentArtist: String = ""
    @Published var currentLine: String = "Tap Start Sync to begin"
    @Published var nextLine: String = ""
    @Published var isSyncing: Bool = false
    @Published var lyricState: LyricState = .idle
    @Published var source: AudioSource = .manual
    @Published var offset: Double = 0.0            // -2.0 ... +2.0 seconds
    @Published var isPlayingNow: Bool = false
    @Published var spotifyConnected: Bool = SpotifyService.shared.isConnected

    private let lyricsService = LyricsService()
    private let musicPlayer = MPMusicPlayerController.systemMusicPlayer
    private let spotify = SpotifyService.shared
    private var lines: [LyricLine] = []
    private var timer: Timer?
    private var activity: Activity<LyricsActivityAttributes>?
    private var lastLoadedKey: String = ""
    private var lastSpotifyPoll: Date = .distantPast
    private var lastElapsed: TimeInterval = 0.0
    private var lastIsPlaying = false

    // Dashboard / Home Screen widget (App Group shared snapshot)
    private let appGroupID = "group.com.personal.carplaylyrics"
    private let sharedDefaults = UserDefaults(suiteName: "group.com.personal.carplaylyrics")
    private var lastWidgetSignature = ""

    // MARK: - Concept C: artwork + ambient tint
    @Published var artworkData: Data?               // small JPEG for UI + widget
    @Published var ambientHex: String = "#22D3EE"    // derived from artwork average
    private var artworkSignature = ""

    /// Guards against a stale fetch overwriting a newer track's lyrics (audit S5).
    private var lyricRequestID = 0

    /// Previous lyric line for the widget's 3-line stack (managed in applyLines).
    private var prevLineText: String = ""

    // MARK: - Widget options (Settings)
    @Published var showUpcomingLine = true {
        didSet {
            // App Group so the widget extension can read it.
            sharedDefaults?.set(showUpcomingLine, forKey: "widgetShowUpcoming")
            pushWidgetSnapshot(playhead: lastElapsed + offset)
        }
    }

    // MARK: - Imported local .lrc library (spec lyrics fallback #1)
    private let libraryURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LyricsLibrary.json")
    @Published private(set) var localLyrics: [String: String] = [:]   // key -> raw LRC

    private let tickInterval = 0.75
    private let spotifyPollInterval: TimeInterval = 2.0

    // MARK: - Sync lifecycle

    func startSync() {
        isSyncing = true
        restartTimer()
        Task { await tick() }
    }

    func stopSync() {
        isSyncing = false
        isPlayingNow = false
        timer?.invalidate()
        timer = nil
        // Freeze the widget on the last line instead of letting it advance
        pushWidgetSnapshot(playhead: lastElapsed + offset)
        Task {
            await activity?.end(dismissalPolicy: .immediate)
            activity = nil
        }
    }

    private func restartTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.tick()
            }
        }
    }

    // MARK: - Background / foreground recovery (spec §9.3)

    /// Called on `scenePhase` changes. iOS suspends Timers while the app is
    /// backgrounded (Maps/Waze/lock screen), so an `active` transition
    /// restarts the timer and immediately re-syncs the current line.
    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            guard isSyncing else { return }
            restartTimer()
            Task { await tick() }
        case .background, .inactive:
            // Keep the timer object; iOS suspends its firing anyway.
            break
        @unknown default:
            break
        }
    }

    // MARK: - Offset control (-2.0s ... +2.0s, spec UI §3.B.4)

    func setOffset(_ value: Double) {
        offset = min(2.0, max(-2.0, value))
        Task { await tick(refreshTracks: false) }
    }

    func resetOffset() {
        setOffset(0.0)
    }

    // MARK: - Manual track lookup

    /// Library tab: queue + play an authorized library song on Apple Music,
    /// then run the normal detection/lyric pipeline for it.
    func playLibraryItem(_ item: MPMediaItem) {
        musicPlayer.setQueue(with: MPMediaItemCollection(items: [item]))
        musicPlayer.play()
        lastLoadedKey = ""          // force a fresh lyric lookup
        lastSpotifyPoll = .distantPast
        Task { await tick() }
    }

    func loadCustomTrack(title: String, artist: String) async {
        currentTrack = title
        currentArtist = artist
        source = .manual
        lastLoadedKey = "manual|\(title)|\(artist)"
        await loadLyrics(for: title, artist: artist)
        updateOrStartLiveActivity(isPlaying: true)
    }

    /// Retry after an error state (spec UI §4).
    func retryLyrics() {
        let parts = lastLoadedKey.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return }
        let title: String
        let artist: String
        if parts.count >= 3 {          // manual|title|artist
            title = String(parts[1])
            artist = String(parts[2])
        } else {                       // title|artist
            title = String(parts[0])
            artist = String(parts[1])
        }
        Task {
            await loadLyrics(for: title, artist: artist)
            updateOrStartLiveActivity(isPlaying: true)
        }
    }

    // MARK: - Spotify connect

    func connectSpotify() async {
        let ok = await spotify.connect()
        spotifyConnected = ok
        if ok, isSyncing {
            Task { await tick() }
        }
    }

    func disconnectSpotify() {
        spotify.disconnect()
        spotifyConnected = false
    }

    // MARK: - Main tick

    private func tick(refreshTracks: Bool = true) async {
        var title: String?
        var artist: String?
        var elapsed: Double = 0
        var isPlaying = false
        var usedSource: AudioSource = source

        let amPlaying = musicPlayer.nowPlayingItem != nil
            && musicPlayer.playbackState == .playing

        if amPlaying {
            let item = musicPlayer.nowPlayingItem!
            title = item.title ?? "Unknown"
            artist = item.artist ?? ""
            elapsed = musicPlayer.currentPlaybackTime
            isPlaying = true
            usedSource = .appleMusic
        } else if spotify.isConnected {
            // Apple Music is not active -> poll Spotify (spec §9.4),
            // throttled to every 2s, extrapolating progress in between.
            if Date().timeIntervalSince(lastSpotifyPoll) >= spotifyPollInterval {
                lastSpotifyPoll = Date()
                if let snap = await spotify.currentlyPlaying() {
                    lastElapsed = snap.elapsed
                    lastIsPlaying = snap.isPlaying
                    lastSpotifyArtURL = snap.artworkURL
                    title = snap.track
                    artist = snap.artist
                    elapsed = snap.elapsed
                    isPlaying = snap.isPlaying
                    usedSource = .spotify
                }
            }
            if title == nil, source == .spotify, lastIsPlaying {
                // Between polls: advance the clock locally for smooth lyrics
                title = currentTrack
                artist = currentArtist
                elapsed = lastElapsed + Date().timeIntervalSince(lastSpotifyPoll)
                isPlaying = true
                usedSource = .spotify
            }
        }

        // Apple Music paused (no Spotify data) -> show the paused AM track
        if title == nil, let item = musicPlayer.nowPlayingItem {
            title = item.title ?? "Unknown"
            artist = item.artist ?? ""
            elapsed = musicPlayer.currentPlaybackTime
            isPlaying = musicPlayer.playbackState == .playing
            usedSource = .appleMusic
        }

        // Nothing detected (e.g. manual mode): keep the display in sync
        // with the offset without re-fetching anything.
        guard let title else {
            lastIsPlaying = isPlaying
            applyLines(elapsed: lastElapsed, isPlaying: lastIsPlaying)
            return
        }

        lastElapsed = elapsed
        lastIsPlaying = isPlaying
        source = usedSource
        let trackKey = "\(title)|\(artist ?? "")"

        if refreshTracks, trackKey != lastLoadedKey {
            lastLoadedKey = trackKey
            currentTrack = title
            currentArtist = artist ?? ""
            await loadLyrics(for: title, artist: artist ?? "")
            await refreshArtwork()
        }

        applyLines(elapsed: elapsed, isPlaying: isPlaying)
    }

    private func loadLyrics(for title: String, artist: String) async {
        lyricRequestID += 1
        let requestID = lyricRequestID            // invalidate in-flight stale fetches
        lyricState = .loading
        currentLine = "Fetching synced lyrics..."
        nextLine = ""

        // 0. Imported local .lrc library — spec-preferred, works offline.
        if localLyrics.isEmpty { loadLocalLibrary() }
        let key = Self.libraryKey(title: title, artist: artist)
        if let lrc = localLyrics[key] {
            let parsed = LyricsService.parseLRC(lrc)
            guard requestID == lyricRequestID else { return }
            if parsed.isEmpty {
                lyricState = .instrumental
                currentLine = "♪ Imported file has no timestamps"
                nextLine = ""
            } else {
                lines = parsed
                lyricState = .ready
            }
            return
        }

        // 1. Network provider (LRCLIB) with disk cache
        let result = await lyricsService.fetch(track: title, artist: artist)
        guard requestID == lyricRequestID else { return }   // track changed while fetching
        switch result {
        case .lines(let fetched):
            lines = fetched
            lyricState = .ready
            if fetched.isEmpty {
                lyricState = .instrumental
                currentLine = "♪ Instrumental / No synced lyrics"
                nextLine = ""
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
    }

    private func applyLines(elapsed: TimeInterval, isPlaying: Bool) {
        isPlayingNow = isPlaying

        // One tested resolver does all line selection (offset applied once).
        let snap = LyricsSyncEngine.snapshot(lines: lines, position: elapsed, offset: offset)
        if snap.hasLines {
            lines = snap.lines
            currentLine = snap.currentText
            nextLine = snap.nextText
            // Spotify-style 3-line stack: the line before the active one.
            if let idx = snap.currentIndex, idx > 0 {
                prevLineText = snap.lines[idx - 1].text
            } else {
                prevLineText = ""
            }
        } else if case .error = lyricState {
            // Keep the error message + Retry affordance visible
        } else {
            currentLine = "♪ Instrumental / No synced lyrics"
            nextLine = ""
            prevLineText = ""
        }

        updateOrStartLiveActivity(isPlaying: isPlaying)
        // Snapshot stores the EFFECTIVE playhead (position + offset) so the
        // widget's own timeline math lands on the same line.
        pushWidgetSnapshot(playhead: elapsed + offset)
    }

    // MARK: - Concept C: artwork + ambient tint

    private var lastSpotifyArtURL: String?

    /// Fetches album art from the active source, stores a widget-sized JPEG in
    /// the App Group, and derives the ambient background tint from it.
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
        guard let image else { return }

        let sig = "\(currentTrack)|\(currentArtist)"
        guard sig != artworkSignature else { return }
        artworkSignature = sig

        // Center-crop to a square, downscale to 256px — small enough for
        // the widget thumbnail and a defaults write.
        let square = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { _ in
            let side = min(image.size.width, image.size.height)
            let from = CGRect(
                x: (image.size.width - side) / 2,
                y: (image.size.height - side) / 2,
                width: side, height: side
            )
            image.draw(in: from)
        }
        guard let jpeg = square.jpegData(compressionQuality: 0.72) else { return }
        artworkData = jpeg
        ambientHex = Self.averageHex(of: square)
        sharedDefaults?.set(jpeg, forKey: "lyricsArtwork")
        WidgetCenter.shared.reloadTimelines(ofKind: "LyricsWidget")
    }

    /// Average color of the downscaled artwork — free, no Vision/CoreML.
    private static func averageHex(of image: UIImage) -> String {
        guard let cg = image.cgImage else { return "#22D3EE" }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(
            data: &pixel, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return "#22D3EE" }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        let luminance = 0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])
        if luminance < 30 || luminance > 235 {
            return "#22D3EE"   // near-black/white art -> keep the default accent
        }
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

    /// Imports a user-supplied LRC document for a track (Settings / Lyrics tab).
    /// Returns the parsed line count so the UI can confirm success.
    @discardableResult
    func importLocalLRC(text: String, track: String, artist: String) -> Int {
        if localLyrics.isEmpty { loadLocalLibrary() }
        let key = Self.libraryKey(title: track, artist: artist)
        localLyrics[key] = text
        saveLocalLibrary()
        let count = LyricsService.parseLRC(text).count
        // If this is the track currently on screen, reload it immediately
        // (works even when playback is paused or in manual mode).
        if currentTrack == track {
            Task {
                await loadLyrics(for: track, artist: currentArtist)
                // Paint immediately — there may be no tick running.
                applyLines(elapsed: lastElapsed, isPlaying: lastIsPlaying)
            }
        }
        return count
    }

    /// Removes every cached + imported lyric (Settings → Clear cache).
    func clearLyricsCache() {
        lyricsService.clearCache()
        localLyrics = [:]
        saveLocalLibrary()
    }

    // MARK: - Dashboard / Home Screen widget

    /// Writes the shared snapshot on every tick (cheap) but only asks
    /// WidgetCenter for a reload when something structural changed —
    /// keeps us inside the ~40-70 reloads/day budget. Lyric advancement
    /// between reloads comes from the widget's own date-based timeline.
    private func pushWidgetSnapshot(playhead: Double) {
        let signature = "\(currentTrack)|\(isPlayingNow)|\(lines.count)|\(offset)"
        let needsReload = signature != lastWidgetSignature
        lastWidgetSignature = signature

        let snapshot = LyricsWidgetSnapshot(
            trackTitle: currentTrack,
            artistName: currentArtist,
            currentLine: currentLine,
            nextLine: nextLine,
            prevLine: prevLineText,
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
        let state = LyricsActivityAttributes.ContentState(
            currentLine: currentLine,
            nextLine: nextLine,
            isPlaying: isPlaying
        )

        if let existing = activity {
            Task {
                await existing.update(ActivityContent(state: state, staleDate: nil))
            }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            let attributes = LyricsActivityAttributes(
                trackTitle: currentTrack,
                artistName: currentArtist
            )
            activity = try? Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
        }
    }
}
