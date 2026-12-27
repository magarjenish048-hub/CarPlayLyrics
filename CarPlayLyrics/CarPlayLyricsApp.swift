import SwiftUI
import UIKit
import MediaPlayer
import UniformTypeIdentifiers

@main
struct CarPlayLyricsApp: App {
    @StateObject private var manager = NowPlayingManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(manager: manager)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Spec §9.3: recover lyric sync immediately on foreground
            manager.handleScenePhase(newPhase)
        }
    }
}

// MARK: - Tab shell (Concept C)

private enum AfterglowTab: Int, CaseIterable {
    case nowPlaying, lyrics, library, settings

    var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .lyrics: return "Lyrics"
        case .library: return "Library"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .nowPlaying: return "play.circle.fill"
        case .lyrics: return "text.alignleft"
        case .library: return "music.note.list"
        case .settings: return "gearshape.fill"
        }
    }
}

struct ContentView: View {
    @ObservedObject var manager: NowPlayingManager
    @State private var tab: AfterglowTab = .nowPlaying

    var body: some View {
        TabView(selection: $tab) {
            NowPlayingTab(manager: manager)
                .tabItem { Label(AfterglowTab.nowPlaying.title, systemImage: AfterglowTab.nowPlaying.icon) }
                .tag(AfterglowTab.nowPlaying)

            LyricsTab(manager: manager)
                .tabItem { Label(AfterglowTab.lyrics.title, systemImage: AfterglowTab.lyrics.icon) }
                .tag(AfterglowTab.lyrics)

            LibraryTab(manager: manager) {
                // Tapping a library song jumps to Now Playing
                withAnimation { tab = .nowPlaying }
            }
            .tabItem { Label(AfterglowTab.library.title, systemImage: AfterglowTab.library.icon) }
            .tag(AfterglowTab.library)

            SettingsTab(manager: manager)
                .tabItem { Label(AfterglowTab.settings.title, systemImage: AfterglowTab.settings.icon) }
                .tag(AfterglowTab.settings)
        }
        .tint(AppColors.accent)
    }
}

// MARK: - Concept C backdrop: blurred artwork + ambient tint

struct ArtworkBackground: View {
    @ObservedObject var manager: NowPlayingManager

    var body: some View {
        ZStack {
            if let data = manager.artworkData, let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: ConceptC.backgroundBlur)
                    .opacity(0.7)
                    .transition(.opacity)
            } else {
                // No artwork yet: the old Midnight Cockpit radial glow
                AmbientGlow()
            }

            // Ambient wash derived from the artwork's average color
            if manager.artworkData != nil {
                Color(hexString: manager.ambientHex)
                    .opacity(ConceptC.ambientOpacity)
            }

            // Scrim so text stays readable over any artwork
            Color.black.opacity(ConceptC.backgroundDim)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: manager.artworkData)
    }
}

/// Standard screen scaffold: backdrop + title + scrollable content.
struct AfterglowScreen<Content: View>: View {
    @ObservedObject var manager: NowPlayingManager
    let title: String
    let content: Content

    init(manager: NowPlayingManager, title: String, @ViewBuilder content: () -> Content) {
        self.manager = manager
        self.title = title
        self.content = content()
    }

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)
            ScrollView {
                VStack(alignment: .leading, spacing: ConceptC.sectionGap) {
                    Text(title)
                        .font(ConceptC.screenTitle)
                        .foregroundStyle(AppColors.textPrimary)
                        .padding(.top, 8)
                    content
                }
                .padding(.horizontal, AppMetrics.cardPadding)
                .padding(.bottom, 32)
            }
        }
    }
}

// MARK: - Status pill (shared)

struct StatusPill: View {
    @ObservedObject var manager: NowPlayingManager

    private var text: String {
        guard manager.isSyncing else { return "Ready" }
        return manager.isPlayingNow ? "Live on CarPlay" : "Paused"
    }
    private var color: Color {
        guard manager.isSyncing else { return AppColors.textMuted }
        return manager.isPlayingNow ? AppColors.accent : AppColors.statusPaused
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(text).font(AppFonts.status).foregroundStyle(color)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppColors.accentSoft.opacity(manager.isSyncing ? 1 : 0), in: Capsule())
            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))

            Spacer()

            Text(manager.source.rawValue)
                .font(AppFonts.timestamp)
                .foregroundStyle(AppColors.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppColors.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
        }
    }
}

// MARK: - Tab 1: Now Playing (concept: cinematic, minimal controls)

struct NowPlayingTab: View {
    @ObservedObject var manager: NowPlayingManager

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)

            VStack(spacing: 18) {
                StatusPill(manager: manager)

                // Hero artwork
                artwork
                    .frame(width: ConceptC.heroArtSize, height: ConceptC.heroArtSize)
                    .shadow(color: .black.opacity(0.55), radius: 30, y: 14)

                VStack(spacing: 4) {
                    Text(manager.currentTrack)
                        .font(ConceptC.rowTitle)
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if !manager.currentArtist.isEmpty {
                        Text(manager.currentArtist)
                            .font(AppFonts.status)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                    }
                }

                // Lyric focus
                lyricBlock
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)

                primaryButton

                offsetControl
                    .padding(.top, 2)
            }
            .padding(.horizontal, AppMetrics.cardPadding)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let data = manager.artworkData, let img = UIImage(data: data) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: AppMetrics.hairline)
                }
        } else {
            RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous)
                .fill(AppColors.surface)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 54, weight: .light))
                        .foregroundStyle(AppColors.textMuted)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous)
                        .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
                }
        }
    }

    @ViewBuilder
    private var lyricBlock: some View {
        switch manager.lyricState {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().tint(AppColors.accent).scaleEffect(0.8)
                Text("Fetching synced lyrics...")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
            }
            .padding(.vertical, 12)

        case .error:
            VStack(spacing: 10) {
                Label(manager.currentLine, systemImage: "wifi.exclamationmark")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.statusError)
                    .multilineTextAlignment(.center)
                retryButton
            }
            .padding(.vertical, 8)

        case .instrumental:
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(AppColors.textMuted)
                Text(manager.currentLine)
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 8)

        case .idle, .ready:
            VStack(spacing: 10) {
                Text(manager.currentLine)
                    .font(ConceptC.display)
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: manager.currentLine)
                    .opacity(manager.isPlayingNow || !manager.isSyncing ? 1 : 0.75)
                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(ConceptC.displayNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .animation(.easeInOut(duration: 0.25), value: manager.nextLine)
                }
            }
        }
    }

    private var retryButton: some View {
        Button {
            haptic()
            manager.retryLyrics()
        } label: {
            Text("Retry")
                .font(AppFonts.status.weight(.semibold))
                .foregroundStyle(AppColors.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppColors.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var primaryButton: some View {
        Button {
            haptic()
            manager.isSyncing ? manager.stopSync() : manager.startSync()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: manager.isSyncing ? "stop.fill" : "play.fill")
                Text(manager.isSyncing ? "Stop Sync" : "Start CarPlay Sync")
                    .fontWeight(.semibold)
            }
            .font(.body)
            .foregroundStyle(manager.isSyncing ? AppColors.textPrimary : Color.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                manager.isSyncing ? AnyShapeStyle(AppColors.surface) : AnyShapeStyle(AppColors.accent),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
        }
        .buttonStyle(.plain)
    }

    private var offsetControl: some View {
        GlassCard {
            VStack(spacing: 10) {
                HStack {
                    Text("Sync Offset")
                        .font(AppFonts.status.weight(.semibold))
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer()
                    Text(String(format: "%+.1fs", manager.offset))
                        .font(AppFonts.timestamp)
                        .foregroundStyle(abs(manager.offset) < 0.05 ? AppColors.textMuted : AppColors.accent)
                    Button {
                        haptic()
                        manager.resetOffset()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption)
                            .foregroundStyle(AppColors.textSecondary)
                            .padding(7)
                            .background(AppColors.accentSoft, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(abs(manager.offset) < 0.05)
                }

                Slider(
                    value: Binding(
                        get: { manager.offset },
                        set: { manager.setOffset($0) }
                    ),
                    in: -2.0...2.0,
                    step: 0.1
                )
                .tint(AppColors.accent)

                HStack {
                    Text("-2.0s").font(AppFonts.timestamp)
                    Spacer()
                    Text("Lyrics earlier").font(AppFonts.timestamp)
                    Spacer()
                    Text("Lyrics later").font(AppFonts.timestamp)
                    Spacer()
                    Text("+2.0s").font(AppFonts.timestamp)
                }
                .foregroundStyle(AppColors.textMuted)
            }
        }
    }
}

// MARK: - Tab 2: Lyrics (full-screen focus + upcoming timeline + manual lookup)

struct LyricsTab: View {
    @ObservedObject var manager: NowPlayingManager

    @State private var manualTitle = ""
    @State private var manualArtist = ""
    @State private var manualExpanded = false

    var body: some View {
        AfterglowScreen(manager: manager, title: "Lyrics") {
            StatusPill(manager: manager)

            // Full-screen lyric focus
            GlassCard {
                VStack(spacing: 14) {
                    Text(manager.currentTrack)
                        .font(AppFonts.status)
                        .foregroundStyle(AppColors.textMuted)
                        .lineLimit(1)

                    Text(manager.currentLine)
                        .font(ConceptC.display)
                        .foregroundStyle(AppColors.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: manager.currentLine)

                    if !manager.nextLine.isEmpty {
                        Text(manager.nextLine)
                            .font(ConceptC.displayNext)
                            .foregroundStyle(AppColors.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }

                    if case .error = manager.lyricState {
                        Button {
                            haptic()
                            manager.retryLyrics()
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                                .font(AppFonts.status.weight(.semibold))
                                .foregroundStyle(AppColors.accent)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(AppColors.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            manualCard
        }
    }

    // MARK: Collapsible manual track lookup

    private var manualCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { manualExpanded.toggle() }
                } label: {
                    HStack {
                        Text("Manual Track Lookup")
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(AppColors.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption)
                            .foregroundStyle(AppColors.textMuted)
                            .rotationEffect(.degrees(manualExpanded ? 180 : 0))
                    }
                }
                .buttonStyle(.plain)

                if manualExpanded {
                    TextField("Song Title", text: $manualTitle)
                        .textFieldStyle(.roundedBorder)
                        .foregroundStyle(AppColors.textPrimary)
                    TextField("Artist Name", text: $manualArtist)
                        .textFieldStyle(.roundedBorder)
                        .foregroundStyle(AppColors.textPrimary)
                    Button {
                        haptic()
                        Task {
                            await manager.loadCustomTrack(title: manualTitle, artist: manualArtist)
                        }
                    } label: {
                        Text("Fetch Lyrics")
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(AppColors.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(manualTitle.isEmpty)
                }
            }
        }
    }
}

// MARK: - Tab 3: Library (authorized media list, zero-cost local API)

struct LibraryTab: View {
    @ObservedObject var manager: NowPlayingManager
    var onPlayed: () -> Void

    @State private var auth = MPMediaLibrary.authorizationStatus()
    @State private var songs: [MPMediaItem] = []
    @State private var search = ""

    private var filtered: [MPMediaItem] {
        guard !search.isEmpty else { return songs }
        let q = search.lowercased()
        return songs.filter {
            ($0.title ?? "").lowercased().contains(q)
                || ($0.artist ?? "").lowercased().contains(q)
        }
    }

    var body: some View {
        AfterglowScreen(manager: manager, title: "Library") {
            switch auth {
            case .authorized:
                content
            case .denied, .restricted:
                guidance(
                    icon: "lock.fill",
                    title: "Access denied",
                    body: "Allow media access in Settings → Privacy & Security → Media & Apple Music."
                )
            case .notDetermined:
                VStack(spacing: 14) {
                    guidance(
                        icon: "music.note",
                        title: "Your songs, one tap away",
                        body: "AFTERGLOW only reads titles, artists and artwork — nothing leaves your iPhone."
                    )
                    Button {
                        haptic()
                        MPMediaLibrary.requestAuthorization { status in
                            DispatchQueue.main.async {
                                auth = status
                                if status == .authorized { loadSongs() }
                            }
                        }
                    } label: {
                        Text("Allow Media Access")
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(AppColors.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            @unknown default:
                EmptyView()
            }
        }
        .onAppear {
            if auth == .authorized, songs.isEmpty { loadSongs() }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search songs or artists", text: $search)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(AppColors.textPrimary)

            if songs.isEmpty {
                Text("No songs found in your library.")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 30)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(Array(filtered.prefix(200).enumerated()), id: \.offset) { _, item in
                        Button {
                            haptic()
                            manager.playLibraryItem(item)
                            onPlayed()
                        } label: {
                            HStack(spacing: 12) {
                                libraryArt(item)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title ?? "Unknown")
                                        .font(ConceptC.rowTitle)
                                        .foregroundStyle(AppColors.textPrimary)
                                        .lineLimit(1)
                                    Text(item.artist ?? "")
                                        .font(AppFonts.timestamp)
                                        .foregroundStyle(AppColors.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.circle")
                                    .foregroundStyle(AppColors.accent)
                            }
                            .padding(10)
                            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func libraryArt(_ item: MPMediaItem) -> some View {
        if let img = item.artwork?.image(at: CGSize(width: 60, height: 60)) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppColors.accentSoft)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "music.note")
                        .foregroundStyle(AppColors.accent)
                }
        }
    }

    private func guidance(icon: String, title: String, body: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(AppColors.accent)
            Text(title)
                .font(ConceptC.rowTitle)
                .foregroundStyle(AppColors.textPrimary)
            Text(body)
                .font(AppFonts.timestamp)
                .foregroundStyle(AppColors.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    private func loadSongs() {
        songs = MPMediaQuery.songs().items ?? []
    }
}

// MARK: - Tab 4: Settings

struct SettingsTab: View {
    @ObservedObject var manager: NowPlayingManager

    @State private var spotifyBusy = false
    @State private var importing = false
    @State private var importMessage: String?
    @State private var confirmClear = false

    var body: some View {
        AfterglowScreen(manager: manager, title: "Settings") {
            spotifyCard
            widgetCard
            importCard
            cacheCard
            aboutCard
        }
    }

    // MARK: Spotify

    private var spotifyCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "music.note.list")
                        .foregroundStyle(AppColors.accent)
                    Text("Spotify Playback")
                        .font(AppFonts.status.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Spacer()
                    Text(manager.spotifyConnected ? "Connected" : "Off")
                        .font(AppFonts.timestamp)
                        .foregroundStyle(manager.spotifyConnected ? AppColors.accent : AppColors.textMuted)
                }

                if !SpotifyService.shared.hasClientID {
                    Text("Paste your Spotify Client ID into SpotifyConfig (SpotifyService.swift) to enable automatic playback detection. Redirect URI: carplaylyrics://callback")
                        .font(AppFonts.timestamp)
                        .foregroundStyle(AppColors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(manager.spotifyConnected
                         ? "Used automatically when Apple Music isn't playing. Sync is best-effort (2 s polls)."
                         : "PKCE sign-in — no client secret stored on device.")
                        .font(AppFonts.timestamp)
                        .foregroundStyle(AppColors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        haptic()
                        spotifyBusy = true
                        Task {
                            if manager.spotifyConnected {
                                manager.disconnectSpotify()
                            } else {
                                await manager.connectSpotify()
                            }
                            spotifyBusy = false
                        }
                    } label: {
                        Text(spotifyBusy ? "Working..." : (manager.spotifyConnected ? "Disconnect" : "Connect Spotify"))
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(AppColors.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(AppColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(spotifyBusy)
                }
            }
        }
    }

    // MARK: Widget options

    private var widgetCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "rectangle.3.group")
                        .foregroundStyle(AppColors.accent)
                    Text("Dashboard & Home Screen Widget")
                        .font(AppFonts.status.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Spacer()
                }
                Toggle(isOn: $manager.showUpcomingLine) {
                    Text("Show upcoming line")
                        .font(AppFonts.timestamp)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .tint(AppColors.accent)
                Text("The widget always shows the current lyric; this adds the preview line beneath it.")
                    .font(AppFonts.timestamp)
                    .foregroundStyle(AppColors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Local .lrc import (spec lyrics fallback #1)

    private var importCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "doc.badge.plus")
                        .foregroundStyle(AppColors.accent)
                    Text("Import Lyrics (.lrc)")
                        .font(AppFonts.status.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Spacer()
                }
                Text("No network needed: pick a plain-text .lrc file and it's stored on-device for the current song (\(manager.currentTrack)). Works fully offline from then on.")
                    .font(AppFonts.timestamp)
                    .foregroundStyle(AppColors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    haptic()
                    importing = true
                } label: {
                    Text("Choose .lrc File")
                        .font(AppFonts.status.weight(.semibold))
                        .foregroundStyle(AppColors.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AppColors.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)

                if let msg = importMessage {
                    Text(msg)
                        .font(AppFonts.timestamp)
                        .foregroundStyle(AppColors.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text]) { result in
            guard case .success(let url) = result else { return }
            guard url.startAccessingSecurityScopedResource() else {
                importMessage = "Couldn't read that file."
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                importMessage = "File wasn't valid UTF-8 text."
                return
            }
            let track = manager.currentTrack
            guard !track.isEmpty, track != "No Song Playing" else {
                importMessage = "Play or look up a song first — the file attaches to the current track."
                return
            }
            let count = manager.importLocalLRC(text: text, track: track, artist: manager.currentArtist)
            importMessage = count > 0
                ? "Imported \(count) timed lines for “\(track)”."
                : "No timestamps found — check it's an .lrc file."
        }
    }

    // MARK: Cache

    private var cacheCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "trash")
                        .foregroundStyle(AppColors.statusError)
                    Text("Lyrics Cache")
                        .font(AppFonts.status.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Spacer()
                }
                Text("Removes downloaded and imported lyrics from this device.")
                    .font(AppFonts.timestamp)
                    .foregroundStyle(AppColors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                if confirmClear {
                    Button {
                        haptic()
                        manager.clearLyricsCache()
                        confirmClear = false
                    } label: {
                        Text("Tap again to confirm deletion")
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(AppColors.statusError)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppColors.statusError.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        haptic()
                        confirmClear = true
                    } label: {
                        Text("Clear Cache")
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(AppColors.statusError)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(AppColors.statusError.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: About

    private var aboutCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("AFTERGLOW")
                    .font(ConceptC.rowTitle)
                    .foregroundStyle(AppColors.textPrimary)
                Text("Zero-cost build: no paid APIs, accounts or hosting. Lyrics from LRCLIB or your own .lrc files. Sync is sampled from the system player every 0.75 s.")
                    .font(AppFonts.timestamp)
                    .foregroundStyle(AppColors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Haptics

func haptic() {
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
}
