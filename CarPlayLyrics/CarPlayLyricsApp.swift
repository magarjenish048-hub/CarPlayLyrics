import SwiftUI
import UIKit
import MediaPlayer
import UniformTypeIdentifiers

// AFTERGLOW — free realistic redesign.
// Same manager API and functionality as before; only the presentation changed.
// No playback controls are shown that the app cannot actually perform:
// the real actions are Start/Stop Sync, sync offset, retry, manual lookup,
// library play, Spotify connect, .lrc import and cache clearing.

@main
struct CarPlayLyricsApp: App {
    @StateObject private var manager = NowPlayingManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(manager: manager)
                .preferredColorScheme(.dark)
                .onOpenURL { manager.handleDeepLink($0) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            manager.handleScenePhase(newPhase)
        }
    }
}

// MARK: - Tab shell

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
        case .nowPlaying: return "music.note"
        case .lyrics: return "quote.bubble"
        case .library: return "music.note.list"
        case .settings: return "gearshape"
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
                withAnimation { tab = .nowPlaying }
            }
            .tabItem { Label(AfterglowTab.library.title, systemImage: AfterglowTab.library.icon) }
            .tag(AfterglowTab.library)

            SettingsTab(manager: manager)
                .tabItem { Label(AfterglowTab.settings.title, systemImage: AfterglowTab.settings.icon) }
                .tag(AfterglowTab.settings)
        }
        .tint(AppColors.accent)
        .onChange(of: manager.requestedTab) { _, newValue in
            if let newValue, let target = AfterglowTab(rawValue: newValue) {
                tab = target
                manager.requestedTab = nil
            }
        }
        .sheet(isPresented: Binding(
            get: { !manager.hasCompletedOnboarding },
            set: { if !$0 { manager.hasCompletedOnboarding = true } }
        )) {
            OnboardingView(manager: manager)
        }
        .fullScreenCover(isPresented: $manager.drivingMode) {
            DrivingModeView(manager: manager)
        }
    }
}

// MARK: - Backdrop: blurred artwork + warm ambient tint

struct ArtworkBackground: View {
    @ObservedObject var manager: NowPlayingManager

    var body: some View {
        ZStack {
            Color.black

            if let data = manager.artworkData, let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: ConceptC.backgroundBlur)
                    .opacity(0.85)
                    .transition(.opacity)

                Color(hexString: manager.ambientHex)
                    .opacity(ConceptC.ambientOpacity)
                    .blendMode(.overlay)
            } else {
                AmbientGlow()
            }

            // Vertical scrim: readable text top and bottom, artwork glow in the middle.
            LinearGradient(
                colors: [
                    Color.black.opacity(0.55),
                    Color.black.opacity(ConceptC.backgroundDim - 0.18),
                    Color.black.opacity(0.82)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: manager.artworkData)
    }
}

/// Standard screen scaffold: backdrop + large title + scrollable content.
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
                        .padding(.top, 10)
                    content
                }
                .padding(.horizontal, AppMetrics.screenPadding)
                .padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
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
    private var dotColor: Color {
        guard manager.isSyncing else { return AppColors.textMuted }
        return manager.isPlayingNow ? AppColors.live : AppColors.statusPaused
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "car.fill")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textSecondary)
                Circle().fill(dotColor).frame(width: 7, height: 7)
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppColors.textPrimary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.35), in: Capsule())
            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))

            Spacer()

            Text(manager.source.rawValue)
                .font(AppFonts.timestamp)
                .foregroundStyle(AppColors.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.30), in: Capsule())
                .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
        }
    }
}

/// Shared glass text field styling (manual lookup + library search).
struct GlassFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(AppColors.textPrimary)
            .tint(AppColors.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )
    }
}

extension View {
    func glassField() -> some View { modifier(GlassFieldStyle()) }
}

// MARK: - Tab 1: Now Playing (artwork hero + lyric hero)

struct NowPlayingTab: View {
    @ObservedObject var manager: NowPlayingManager

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)

            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 12) {
                        Text("A F T E R G L O W")
                            .font(AppFonts.eyebrow)
                            .tracking(3)
                            .foregroundStyle(AppColors.textSecondary)
                        StatusPill(manager: manager)
                    }

                    artwork
                        .frame(maxWidth: ConceptC.heroArtSize)
                        .aspectRatio(1, contentMode: .fit)
                        .shadow(color: .black.opacity(0.6), radius: 36, y: 18)

                    VStack(spacing: 3) {
                        Text(manager.currentTrack)
                            .font(AppFonts.trackTitle)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if !manager.currentArtist.isEmpty {
                            Text(manager.currentArtist)
                                .font(.body)
                                .foregroundStyle(AppColors.accent)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    if manager.progress >= 0 {
                        ProgressView(value: manager.progress)
                            .tint(AppColors.accent)
                    }

                    lyricBlock
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 118)

                    HStack(spacing: 12) {
                        Button {
                            haptic()
                            manager.toggleFavourite()
                        } label: {
                            Label(manager.isCurrentFavourite ? "Favourited" : "Favourite",
                                  systemImage: manager.isCurrentFavourite ? "heart.fill" : "heart")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(manager.isCurrentFavourite ? AppColors.accent : AppColors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(AppColors.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
                        }
                        .buttonStyle(.plain)

                        Button {
                            haptic()
                            manager.drivingMode = true
                        } label: {
                            Label("Driving", systemImage: "car.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppColors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(AppColors.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
                        }
                        .buttonStyle(.plain)
                    }

                    primaryButton
                    offsetControl
                }
                .padding(.horizontal, AppMetrics.screenPadding)
                .padding(.vertical, 14)
            }
            .scrollIndicators(.hidden)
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
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: AppMetrics.hairline)
                }
        } else {
            RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous)
                .fill(AppColors.ambientGradient)
                .overlay {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .font(.system(size: 56, weight: .light))
                            .foregroundStyle(AppColors.accent)
                        Text("Play a song to begin")
                            .font(.subheadline)
                            .foregroundStyle(AppColors.textSecondary)
                    }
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
            VStack(spacing: 12) {
                ProgressView().tint(AppColors.accent)
                Text("Fetching synced lyrics…")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
            }

        case .error:
            VStack(spacing: 12) {
                Label(manager.currentLine, systemImage: "wifi.exclamationmark")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.statusError)
                    .multilineTextAlignment(.center)
                retryButton
            }

        case .instrumental:
            VStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(AppColors.accent)
                Text(manager.currentLine)
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
            }

        case .idle, .ready, .plain:
            VStack(spacing: 12) {
                KaraokeLine(manager: manager, fontSize: 30)
                    .opacity(manager.isPlayingNow || !manager.isSyncing ? 1 : 0.72)
                if manager.lyricState == .plain {
                    Text("Plain lyrics · not timed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppColors.textMuted)
                }

                Capsule()
                    .fill(AppColors.sunsetGradient)
                    .frame(width: 44, height: 4)

                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(ConceptC.displayNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .contentTransition(.opacity)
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
            Label("Retry", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.accent)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(AppColors.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var primaryButton: some View {
        Button {
            haptic()
            if manager.isSyncing { manager.stopSync() } else { manager.startSync() }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: manager.isSyncing ? "stop.fill" : "arrow.triangle.2.circlepath")
                Text(manager.isSyncing ? "Stop Sync" : "Start Sync")
                    .fontWeight(.semibold)
            }
            .font(.body)
            .foregroundStyle(manager.isSyncing ? AppColors.textPrimary : Color.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                manager.isSyncing ? AnyShapeStyle(AppColors.surfaceStrong) : AnyShapeStyle(Color.white),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
            .shadow(color: manager.isSyncing ? .clear : AppColors.accent.opacity(0.35), radius: 18, y: 8)
        }
        .buttonStyle(.plain)
    }

    private var offsetControl: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Sync Offset")
                    .font(.subheadline.weight(.medium))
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.textSecondary)
                        .padding(7)
                        .background(AppColors.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(abs(manager.offset) < 0.05)
                .opacity(abs(manager.offset) < 0.05 ? 0.4 : 1)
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
                Text("Lyrics earlier · saved per song")
                Spacer()
                Text("Lyrics later")
            }
            .font(.caption2)
            .foregroundStyle(AppColors.textMuted)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Tab 2: Lyrics (karaoke focus + manual lookup)

struct LyricsTab: View {
    @ObservedObject var manager: NowPlayingManager

    @State private var manualTitle = ""
    @State private var manualArtist = ""
    @State private var manualExpanded = false

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    trackHeader

                    // Karaoke block: current line is the hero, next line fades.
                    VStack(spacing: 16) {
                        if !manager.previousLine.isEmpty {
                            Text(manager.previousLine)
                                .font(.system(size: 17, weight: .medium, design: .rounded))
                                .foregroundStyle(AppColors.textMuted)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        KaraokeLine(manager: manager, fontSize: 38)
                            .frame(maxWidth: .infinity)
                            .opacity(manager.isPlayingNow || !manager.isSyncing ? 1 : 0.72)

                        Capsule()
                            .fill(AppColors.sunsetGradient)
                            .frame(width: 44, height: 4)

                        if !manager.nextLine.isEmpty {
                            Text(manager.nextLine)
                                .font(.system(size: 21, weight: .medium, design: .rounded))
                                .foregroundStyle(AppColors.textSecondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                                .contentTransition(.opacity)
                                .animation(.easeInOut(duration: 0.25), value: manager.nextLine)
                        }

                        if case .loading = manager.lyricState {
                            HStack(spacing: 8) {
                                ProgressView().tint(AppColors.accent).scaleEffect(0.85)
                                Text("Fetching synced lyrics…")
                                    .font(.subheadline)
                                    .foregroundStyle(AppColors.textMuted)
                            }
                        }

                        if case .error = manager.lyricState {
                            Button {
                                haptic()
                                manager.retryLyrics()
                            } label: {
                                Label("Retry", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppColors.accent)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                                    .background(AppColors.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 300)
                    .padding(.vertical, 12)

                    HStack {
                        Spacer()
                        Label(manager.lyricState == .plain ? "Plain lyrics · not timed" : (manager.isSyncing ? "Lyrics · Synced" : "Lyrics · Not syncing"),
                              systemImage: "mic.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppColors.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.32), in: Capsule())
                            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
                        Spacer()
                    }

                    manualCard
                }
                .padding(.horizontal, AppMetrics.screenPadding)
                .padding(.vertical, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var trackHeader: some View {
        HStack(spacing: 12) {
            if let data = manager.artworkData, let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.ambientGradient)
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: "music.note")
                            .foregroundStyle(AppColors.accent)
                    }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(manager.currentTrack)
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)
                if !manager.currentArtist.isEmpty {
                    Text(manager.currentArtist)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            StatusDot(manager: manager)
        }
    }

    private var manualCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) { manualExpanded.toggle() }
                } label: {
                    HStack(spacing: 12) {
                        CardIcon(systemName: "magnifyingglass")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Manual Track Lookup")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppColors.textPrimary)
                            Text("Fetch lyrics for any song")
                                .font(.caption)
                                .foregroundStyle(AppColors.textMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.textMuted)
                            .rotationEffect(.degrees(manualExpanded ? 180 : 0))
                    }
                }
                .buttonStyle(.plain)

                if manualExpanded {
                    TextField("Song Title", text: $manualTitle)
                        .glassField()
                        .autocorrectionDisabled()
                    TextField("Artist Name", text: $manualArtist)
                        .glassField()
                        .autocorrectionDisabled()
                    Button {
                        haptic()
                        Task {
                            await manager.loadCustomTrack(title: manualTitle, artist: manualArtist)
                        }
                    } label: {
                        Text("Fetch Lyrics")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(manualTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(manualTitle.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
                }
            }
        }
    }
}

/// Small live/paused dot reused in headers.
struct StatusDot: View {
    @ObservedObject var manager: NowPlayingManager
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(manager.isSyncing
                      ? (manager.isPlayingNow ? AppColors.live : AppColors.statusPaused)
                      : AppColors.textMuted)
                .frame(width: 7, height: 7)
            Text(manager.isSyncing ? (manager.isPlayingNow ? "Live" : "Paused") : "Ready")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.32), in: Capsule())
        .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
    }
}

// MARK: - Tab 3: Library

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
                VStack(spacing: 16) {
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
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.white, in: Capsule())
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
        VStack(alignment: .leading, spacing: 16) {
            if search.isEmpty, !manager.favourites.isEmpty {
                SectionLabel(text: "Favourites")
                historyRows(manager.favourites)
            }
            if search.isEmpty, !manager.recentlyPlayed.isEmpty {
                SectionLabel(text: "Recently Played")
                historyRows(Array(manager.recentlyPlayed.prefix(8)))
            }
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppColors.textMuted)
                TextField("Search songs, artists", text: $search)
                    .font(.body)
                    .foregroundStyle(AppColors.textPrimary)
                    .tint(AppColors.accent)
                    .autocorrectionDisabled()
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppColors.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )

            if songs.isEmpty {
                Text("No songs found in your library.")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 36)
            } else if filtered.isEmpty {
                Text("No matches for “\(search)”.")
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 36)
            } else {
                SectionLabel(text: search.isEmpty ? "Your Music" : "Results")

                LazyVStack(spacing: 4) {
                    ForEach(Array(filtered.prefix(200).enumerated()), id: \.offset) { _, item in
                        Button {
                            haptic()
                            manager.playLibraryItem(item)
                            onPlayed()
                        } label: {
                            HStack(spacing: 13) {
                                libraryArt(item)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title ?? "Unknown")
                                        .font(ConceptC.rowTitle)
                                        .foregroundStyle(AppColors.textPrimary)
                                        .lineLimit(1)
                                    Text(item.artist ?? "")
                                        .font(.caption)
                                        .foregroundStyle(AppColors.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(AppColors.accent)
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Divider()
                            .overlay(Color.white.opacity(0.07))
                            .padding(.leading, 73)
                    }
                }
            }
        }
    }

    private func historyRows(_ refs: [TrackRef]) -> some View {
        LazyVStack(spacing: 4) {
            ForEach(refs) { ref in
                Button {
                    haptic()
                    Task { await manager.loadCustomTrack(title: ref.title, artist: ref.artist) }
                    onPlayed()
                } label: {
                    HStack(spacing: 13) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AppColors.ambientGradient)
                            .frame(width: 52, height: 52)
                            .overlay {
                                Image(systemName: manager.favourites.contains(ref) ? "heart.fill" : "clock.arrow.circlepath")
                                    .foregroundStyle(AppColors.accent)
                            }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ref.title)
                                .font(ConceptC.rowTitle)
                                .foregroundStyle(AppColors.textPrimary)
                                .lineLimit(1)
                            Text(ref.artist)
                                .font(.caption)
                                .foregroundStyle(AppColors.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "text.quote")
                            .foregroundStyle(AppColors.accent)
                    }
                    .padding(.vertical, 7)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func libraryArt(_ item: MPMediaItem) -> some View {
        if let img = item.artwork?.image(at: CGSize(width: 104, height: 104)) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppColors.ambientGradient)
                .frame(width: 52, height: 52)
                .overlay {
                    Image(systemName: "music.note")
                        .foregroundStyle(AppColors.accent)
                }
        }
    }

    private func guidance(icon: String, title: String, body: String) -> some View {
        GlassCard {
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(AppColors.accent)
                Text(title)
                    .font(ConceptC.rowTitle)
                    .foregroundStyle(AppColors.textPrimary)
                Text(body)
                    .font(.caption)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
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
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Playback")
                spotifyCard
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Sync")
                syncCard
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Display")
                widgetCard
                drivingCard
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Lyrics")
                importCard
                cacheCard
            }
            aboutCard
        }
    }

    private func cardHeader(icon: String, title: String, trailing: String? = nil,
                            trailingColor: Color = AppColors.textMuted) -> some View {
        HStack(spacing: 12) {
            CardIcon(systemName: icon)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(trailingColor)
            }
        }
    }

    private func cardBody(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(AppColors.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Spotify

    private var spotifyCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(
                    icon: "music.note.list",
                    title: "Spotify Playback",
                    trailing: manager.spotifyConnected ? "Connected" : "Off",
                    trailingColor: manager.spotifyConnected ? AppColors.live : AppColors.textMuted
                )

                if !SpotifyService.shared.hasClientID {
                    cardBody("Paste your Spotify Client ID into SpotifyConfig (SpotifyService.swift) to enable automatic playback detection. Redirect URI: carplaylyrics://callback")
                } else {
                    cardBody(manager.spotifyConnected
                             ? "Used automatically when Apple Music isn't playing. Sync is best-effort (2 s polls)."
                             : "PKCE sign-in — no client secret stored on device.")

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
                        Text(spotifyBusy ? "Working…" : (manager.spotifyConnected ? "Disconnect" : "Connect Spotify"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppColors.accent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(AppColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(spotifyBusy)
                }
            }
        }
    }

    // MARK: Widget options

    private var syncCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(icon: "metronome", title: "Sync Accuracy")
                Toggle(isOn: $manager.rememberOffsetPerSong) {
                    Text("Remember offset for each song")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .tint(AppColors.accent)
                Toggle(isOn: $manager.wordKaraokeEnabled) {
                    Text("Word-by-word karaoke when available")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .tint(AppColors.accent)
                cardBody("Offset is saved per song and reapplied automatically. Word timing only appears on songs whose lyrics include it; otherwise lines sync as normal.")
            }
        }
    }

    private var drivingCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(icon: "car.fill", title: "Driving Mode")
                cardBody("Huge lyric, next line, nothing to scroll. Tap anywhere to exit. Set it up before driving.")
                Button {
                    haptic()
                    manager.drivingMode = true
                } label: {
                    Text("Open Driving Mode")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var widgetCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(icon: "rectangle.3.group", title: "Dashboard & Home Screen Widget")

                Toggle(isOn: $manager.showUpcomingLine) {
                    Text("Show upcoming line")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }
                .tint(AppColors.accent)

                cardBody("The widget and Live Activity always show the current lyric; this adds the preview line beneath it.")
            }
        }
    }

    // MARK: Local .lrc import

    private var importCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(icon: "doc.badge.plus", title: "Import Lyrics (.lrc)")

                cardBody("No network needed: pick a plain-text .lrc file and it's stored on-device for the current song (\(manager.currentTrack)). Works fully offline from then on.")

                Button {
                    haptic()
                    importing = true
                } label: {
                    Text("Choose .lrc File")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(AppColors.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)

                if let msg = importMessage {
                    Text(msg)
                        .font(.caption)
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
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CardIcon(systemName: "trash", tint: AppColors.statusError)
                    Text("Lyrics Cache")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Spacer()
                }

                cardBody("Removes downloaded and imported lyrics from this device.")

                if confirmClear {
                    Button {
                        haptic()
                        manager.clearLyricsCache()
                        confirmClear = false
                    } label: {
                        Text("Tap again to confirm deletion")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppColors.statusError)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(AppColors.statusError.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        haptic()
                        confirmClear = true
                    } label: {
                        Text("Clear Cache")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppColors.statusError)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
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
            VStack(alignment: .leading, spacing: 8) {
                Text("A F T E R G L O W")
                    .font(AppFonts.eyebrow)
                    .tracking(2.4)
                    .foregroundStyle(AppColors.accent)
                cardBody("Zero-cost build: no paid APIs, accounts or hosting. Lyrics from LRCLIB or your own .lrc files. Sync is sampled from the system player every 0.75 s.")
                cardBody("CarPlay note: this free build shows lyrics through the Live Activity / dashboard widget. A full-screen custom CarPlay app needs Apple's paid developer program and a CarPlay entitlement, and even then Apple only allows its own templates.")
            }
        }
    }
}

// MARK: - Haptics

func haptic() {
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
}
