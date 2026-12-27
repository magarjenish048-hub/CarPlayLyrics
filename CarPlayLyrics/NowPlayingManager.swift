import Foundation
import MediaPlayer
import ActivityKit
import WidgetKit
import SwiftUI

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
            applyLines(elapsed: lastElapsed + offset, isPlaying: lastIsPlaying)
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
        }

        applyLines(elapsed: elapsed + offset, isPlaying: isPlaying)
    }

    private func loadLyrics(for title: String, artist: String) async {
        lyricState = .loading
        currentLine = "Fetching synced lyrics..."
        nextLine = ""

        let result = await lyricsService.fetch(track: title, artist: artist)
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
        if lines.isEmpty {
            if case .error = lyricState {
                // Keep the error message + Retry affordance visible
            } else {
                currentLine = "♪ Instrumental / No synced lyrics"
                nextLine = ""
            }
        } else if let idx = lines.lastIndex(where: { $0.timestamp <= elapsed }) {
            currentLine = lines[idx].text
            nextLine = (idx + 1 < lines.count) ? lines[idx + 1].text : ""
        } else {
            currentLine = lines.first?.text ?? "♪"
            nextLine = lines.dropFirst().first?.text ?? ""
        }
        updateOrStartLiveActivity(isPlaying: isPlaying)
        pushWidgetSnapshot(playhead: elapsed)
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
