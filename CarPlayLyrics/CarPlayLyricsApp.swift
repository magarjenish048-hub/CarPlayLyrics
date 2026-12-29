import SwiftUI
import UIKit
import MediaPlayer
import UniformTypeIdentifiers

// AFTERGLOW — presentation layer.
// Root layout rule (Dec 27 overflow fix): every scrollable screen's content
// is pinned to `viewport width - 40` inside 20pt horizontal margins via
// AGConstrainedScroll, so no lyric, artist name, card or row can ever widen
// the page or clip against the screen edges. Long text additionally wraps
// (afterglowWrapped / fixedSize + lineLimit + minimumScaleFactor).
// The native floating TabView tab bar is kept as-is; only its tint follows
// the chosen accent, with a haptic + spring on tab change.
// v3.1: width-capped content (artwork hero) must use afterglowCentered(),
// never afterglowConstrained() (leading-aligned — it pinned the hero to
// the left margin), and scroll content always clears the floating tab bar.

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

// MARK: - Accent helper

private func agAccent(_ rawValue: String) -> AfterglowAccent {
    AfterglowAccent(rawValue: rawValue) ?? .amber
}

private func agFormatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

// MARK: - Constrained scrolling (the overflow root fix)

/// ScrollView whose content column is exactly `viewport - 40` wide with
/// 20pt margins on each side. Children receive a fixed width proposal, so
/// long unbreakable-ish text wraps/truncates instead of widening the page.
private struct AGConstrainedScroll<Content: View>: View {
    let alignment: HorizontalAlignment
    let spacing: CGFloat
    let topPadding: CGFloat
    let bottomPadding: CGFloat
    @ViewBuilder let content: () -> Content

    init(alignment: HorizontalAlignment = .leading,
         spacing: CGFloat = 20,
         topPadding: CGFloat = 14,
         bottomPadding: CGFloat = AppMetrics.tabBarClearance,
         @ViewBuilder content: @escaping () -> Content) {
        self.alignment = alignment
        self.spacing = spacing
        self.topPadding = topPadding
        self.bottomPadding = bottomPadding
        self.content = content
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: alignment, spacing: spacing) {
                    content()
                }
                // Column is exactly the shared content width inside 20pt
                // margins each side: total width == viewport, margins
                // symmetrical at any width (320/393/430).
                .frame(width: AppMetrics.contentWidth(for: geo.size.width),
                       alignment: alignment == .center ? .center : .leading)
                .padding(.horizontal, AppMetrics.screenPadding)
                .padding(.top, topPadding)
                // Never less than tab-bar clearance, whatever the caller
                // asked for: the floating tab bar overlays scroll content
                // on iOS 26, so the last row (controls / primary button /
                // offset) must be scrollable fully above it.
                .padding(.bottom, AppMetrics.scrollBottomPadding(bottomPadding))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scrollIndicators(.hidden)
        }
    }
}

/// Thin progress bar that can never exceed its proposed width.
private struct AGProgressBar: View {
    let progress: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Song progress")
        .accessibilityValue("\(Int(min(max(progress, 0), 1) * 100)) percent")
    }
}

// MARK: - Tab shell (native floating tab bar, tinted only)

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
    @AppStorage(AfterglowPrefs.accent) private var accentRaw = AfterglowAccent.amber.rawValue

    private var theme: AfterglowAccent { agAccent(accentRaw) }

    var body: some View {
        TabView(selection: $tab) {
            NowPlayingTab(manager: manager)
                .tabItem { Label(AfterglowTab.nowPlaying.title, systemImage: AfterglowTab.nowPlaying.icon) }
                .tag(AfterglowTab.nowPlaying)

            LyricsTab(manager: manager)
                .tabItem { Label(AfterglowTab.lyrics.title, systemImage: AfterglowTab.lyrics.icon) }
                .tag(AfterglowTab.lyrics)

            LibraryTab(manager: manager) {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { tab = .nowPlaying }
            }
            .tabItem { Label(AfterglowTab.library.title, systemImage: AfterglowTab.library.icon) }
            .tag(AfterglowTab.library)

            SettingsTab(manager: manager)
                .tabItem { Label(AfterglowTab.settings.title, systemImage: AfterglowTab.settings.icon) }
                .tag(AfterglowTab.settings)
        }
        .tint(theme.color)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: tab)
        .animation(.easeInOut(duration: 0.3), value: accentRaw)
        .onChange(of: tab) { _, _ in haptic() }
        .onChange(of: manager.requestedTab) { _, newValue in
            if let newValue, let target = AfterglowTab(rawValue: newValue) {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { tab = target }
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

// MARK: - Backdrop: blurred artwork glow + animated aurora + rich scrim

struct ArtworkBackground: View {
    @ObservedObject var manager: NowPlayingManager
    @AppStorage(AfterglowPrefs.accent) private var accentRaw = AfterglowAccent.amber.rawValue
    @AppStorage(AfterglowPrefs.bgIntensity) private var bgIntensity = 0.65
    @AppStorage(AfterglowPrefs.bgBlur) private var bgBlur = 72.0
    @AppStorage(AfterglowPrefs.animations) private var animations = true

    private var theme: AfterglowAccent { agAccent(accentRaw) }
    private var ambient: Color { Color(hexString: manager.ambientHex) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Deep base so a saturated ambient colour (e.g. flat red
                // artwork) can never dominate the whole screen.
                LinearGradient(
                    colors: [Color.black, theme.soft.opacity(0.55), Color.black],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let data = manager.artworkData, let img = UIImage(data: data) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: bgBlur)
                        .saturation(1.15)
                        .opacity(0.38 + 0.34 * min(max(bgIntensity, 0), 1))
                        .transition(.opacity)

                    ambient
                        .opacity(0.16 * min(max(bgIntensity, 0), 1))
                        .blendMode(.overlay)
                }

                // Animated aurora glow (respects Reduce Motion internally).
                AuroraOrbs(base: ambient,
                           accent: theme.color,
                           intensity: bgIntensity,
                           animated: animations)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                // Rich multi-stop scrim: artwork glows through the middle,
                // text stays readable at the top and bottom.
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.68),
                        theme.color.opacity(0.10),
                        Color.black.opacity(0.28),
                        ambient.opacity(0.10),
                        Color.black.opacity(0.88)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [Color.clear, Color.black.opacity(0.5)],
                    center: .center,
                    startRadius: geo.size.width * 0.35,
                    endRadius: max(geo.size.width, geo.size.height) * 0.85
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: manager.artworkData)
        .animation(.easeInOut(duration: 0.35), value: accentRaw)
    }
}

/// Standard screen scaffold: backdrop + large title + constrained content.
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
            AGConstrainedScroll(alignment: .leading, spacing: ConceptC.sectionGap, topPadding: 10) {
                Text(title)
                    .font(ConceptC.screenTitle)
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .allowsTightening(true)
                    .afterglowConstrained()
                content
            }
        }
    }
}

// MARK: - Status pill (shared, overflow-safe)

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
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .allowsTightening(true)
            }
            .layoutPriority(1)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.35), in: Capsule())
            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))

            Spacer(minLength: 8)

            Text(manager.source.rawValue)
                .font(AppFonts.timestamp)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.8)
                .allowsTightening(true)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.30), in: Capsule())
                .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
        }
        .afterglowConstrained()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(text), source \(manager.source.rawValue)")
    }
}

/// Shared glass text field styling (manual lookup + library search).
struct GlassFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(AppColors.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )
            .afterglowConstrained()
    }
}

extension View {
    func glassField() -> some View { modifier(GlassFieldStyle()) }
}

// MARK: - Tab 1: Now Playing (artwork hero + lyric hero)

struct NowPlayingTab: View {
    @ObservedObject var manager: NowPlayingManager
    @AppStorage(AfterglowPrefs.accent) private var accentRaw = AfterglowAccent.amber.rawValue

    private var theme: AfterglowAccent { agAccent(accentRaw) }

    var body: some View {
        GeometryReader { geo in
        ZStack {
            ArtworkBackground(manager: manager)

            AGConstrainedScroll(alignment: .center, spacing: 16, topPadding: 14) {
                VStack(spacing: 12) {
                    Text("V E R S E")
                        .font(AppFonts.eyebrow)
                        .tracking(3)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    StatusPill(manager: manager)
                }
                .afterglowConstrained()

                // Responsive: never wider than the content column (so it
                // stays dead-centre with equal margins), capped at 320,
                // and shrinks on shorter screens so title / progress /
                // lyric card / controls fit without crowding.
                artworkHero(size: AppMetrics.heroSide(
                    viewportWidth: geo.size.width, viewportHeight: geo.size.height
                ))
                    .afterglowCentered()

                VStack(spacing: 4) {
                    Text(manager.currentTrack)
                        .font(AppFonts.trackTitle)
                        .foregroundStyle(AppColors.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.72)
                        .allowsTightening(true)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    if !manager.currentArtist.isEmpty {
                        Text(manager.currentArtist)
                            .font(.body)
                            .foregroundStyle(theme.color)
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.8)
                            .allowsTightening(true)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .afterglowCentered()

                progressRow
                    .afterglowCentered()

                GlassCard {
                    lyricBlock
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 128)
                        .afterglowConstrained()
                }
                .afterglowConstrained()

                // Spec 5.x: match confidence + manual sync offset are
                // visible ON SCREEN (badges), not buried only in Settings.
                syncStatusRow
                    .afterglowCentered()

                LyricControlsRow(manager: manager)
                    .afterglowCentered()

                primaryButton
                    .afterglowConstrained()
                offsetControl
                    .afterglowConstrained()
            }
        }
        }
    }

    // MARK: Artwork hero with reflection

    private func artworkHero(size: CGFloat) -> some View {
        VStack(alignment: .center, spacing: 6) {
            artwork
                .frame(width: size, height: size)
                .clipped()
                .shadow(color: theme.color.opacity(0.35), radius: 30, y: 14)
                .shadow(color: .black.opacity(0.6), radius: 36, y: 18)
                .accessibilityLabel(manager.currentArtist.isEmpty
                                    ? "Artwork for \(manager.currentTrack)"
                                    : "Artwork for \(manager.currentTrack) by \(manager.currentArtist)")

            // Reflection is locked to the artwork's exact width and a
            // short fixed height, clipped: it can never widen or shift
            // the hero column.
            reflectionArtwork
                .frame(width: size, height: 36)
                .clipped()
                .scaleEffect(x: 1, y: -1)
                .mask(
                    LinearGradient(colors: [Color.white.opacity(0.55), Color.clear],
                                   startPoint: .top, endPoint: .bottom)
                )
                .opacity(0.32)
                .blur(radius: 1.5)
                .accessibilityHidden(true)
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
                .fill(theme.gradient)
                .overlay {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .font(.system(size: 56, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.9))
                        Text("Play a song to begin")
                            .font(.subheadline)
                            .foregroundStyle(Color.white.opacity(0.85))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous)
                        .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
                }
        }
    }

    @ViewBuilder
    private var reflectionArtwork: some View {
        if let data = manager.artworkData, let img = UIImage(data: data) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: ConceptC.artworkRadius, style: .continuous)
                .fill(theme.gradient)
        }
    }

    // MARK: Equalizer + progress

    private var progressRow: some View {
        HStack(spacing: 14) {
            EqualizerBars(isPlaying: manager.isPlayingNow, color: theme.color)
                .accessibilityLabel(manager.isPlayingNow ? "Playing" : "Not playing")

            if manager.progress >= 0 {
                VStack(spacing: 6) {
                    AGProgressBar(progress: manager.progress, color: theme.color)
                    HStack(spacing: 8) {
                        Text(agFormatTime(manager.elapsed))
                            .font(AppFonts.timestamp)
                            .monospacedDigit()
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(agFormatTime(manager.duration))
                            .font(AppFonts.timestamp)
                            .monospacedDigit()
                            .foregroundStyle(AppColors.textMuted)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)
            } else {
                Text(manager.isPlayingNow ? "Playing now" : "Progress unavailable")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .allowsTightening(true)
            }
        }
        // Full column width; when progress is unavailable the
        // equalizer + label group sits centred instead of hugging
        // the left margin.
        .frame(maxWidth: .infinity,
               alignment: manager.progress >= 0 ? .leading : .center)
        .padding(.horizontal, 4)
    }

    // MARK: Lyric states

    @ViewBuilder
    private var lyricBlock: some View {
        switch manager.lyricState {
        case .loading:
            VStack(spacing: 12) {
                ProgressView().tint(theme.color)
                Text("Fetching synced lyrics…")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
            }

        case .error:
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(AppColors.statusError)
                Text(manager.currentLine.isEmpty ? "Lyrics couldn't be loaded." : manager.currentLine)
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                HStack(spacing: 10) {
                    retryButton
                    // Spec 6.5: the error state offers Manual Lookup too —
                    // jumps to the Lyrics tab with the card already open.
                    Button {
                        haptic()
                        manager.manualLookupExpanded = true
                        manager.requestedTab = 1 // AfterglowTab.lyrics
                    } label: {
                        Label("Manual Lookup", systemImage: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.color)
                            .lineLimit(1)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(
                                Capsule().strokeBorder(theme.color.opacity(0.5), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open manual track lookup")
                }
            }

        case .instrumental:
            VStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(theme.color)
                Text(manager.currentLine.isEmpty ? "Instrumental" : manager.currentLine)
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
            }

        case .idle:
            VStack(spacing: 10) {
                Image(systemName: "quote.bubble")
                    .font(.title2)
                    .foregroundStyle(theme.color)
                Text(manager.currentLine.isEmpty ? "Your lyrics will appear here" : manager.currentLine)
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                Text("Start sync while a song is playing.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
            }

        case .ready, .plain:
            VStack(spacing: 12) {
                KaraokeLine(manager: manager, fontSize: 30)
                    .frame(maxWidth: .infinity)
                    .afterglowConstrained()
                    .opacity(manager.isPlayingNow || !manager.isSyncing ? 1 : 0.72)
                if manager.lyricState == .plain {
                    Text("Plain lyrics · not timed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppColors.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Capsule()
                    .fill(theme.gradient)
                    .frame(width: 44, height: 4)

                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(ConceptC.displayNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .allowsTightening(true)
                        .afterglowWrapped(alignment: .center)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: manager.nextLine)
                }
            }
        }
    }

    // MARK: Sync status badges (confidence + offset, always visible)

    @ViewBuilder
    private var syncStatusRow: some View {
        let hasOffset = abs(manager.offset) >= 0.05
        let showConfidence = manager.lyricState == .ready
        if hasOffset || showConfidence {
            HStack(spacing: 8) {
                if showConfidence {
                    statusPill(
                        text: manager.matchIsApproximate ? "Approx match" : "Synced",
                        icon: manager.matchIsApproximate ? "scope" : "checkmark.circle.fill",
                        color: manager.matchIsApproximate ? AppColors.statusWarning : theme.color
                    )
                }
                if hasOffset {
                    statusPill(
                        text: String(format: "Sync %+.1fs", manager.offset),
                        icon: "slider.horizontal.3",
                        color: theme.color
                    )
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .combine)
        }
    }

    private func statusPill(text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(color.opacity(0.14))
        )
        .overlay(
            Capsule().strokeBorder(color.opacity(0.35), lineWidth: 0.75)
        )
    }

    private var retryButton: some View {
        Button {
            haptic()
            manager.retryLyrics()
        } label: {
            Label("Retry", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.color)
                .lineLimit(1)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(theme.soft, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Retry fetching lyrics")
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
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .font(.body)
            .foregroundStyle(manager.isSyncing ? AppColors.textPrimary : Color.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                manager.isSyncing ? AnyShapeStyle(AppColors.surfaceStrong) : AnyShapeStyle(theme.gradient),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
            .shadow(color: manager.isSyncing ? .clear : theme.color.opacity(0.4), radius: 18, y: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(manager.isSyncing ? "Stop sync" : "Start sync")
    }

    private var offsetControl: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("Sync Offset")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(String(format: "%+.1fs", manager.offset))
                    .font(AppFonts.timestamp)
                    .monospacedDigit()
                    .foregroundStyle(abs(manager.offset) < 0.05 ? AppColors.textMuted : theme.color)
                    .lineLimit(1)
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
                .accessibilityLabel("Reset sync offset")
            }

            Slider(
                value: Binding(
                    get: { manager.offset },
                    set: { manager.setOffset($0) }
                ),
                in: -2.0...2.0,
                step: 0.1
            )
            .tint(theme.color)
            .accessibilityLabel("Sync offset in seconds")

            HStack(spacing: 8) {
                Text("Lyrics earlier · saved per song")
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text("Lyrics later")
                    .lineLimit(1)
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
    @AppStorage(AfterglowPrefs.accent) private var accentRaw = AfterglowAccent.amber.rawValue

    @State private var manualTitle = ""
    @State private var manualArtist = ""
    // Manual Lookup expansion lives on the manager so the Now Playing
    // error state can open it remotely (spec 6.5: error offers Retry AND
    // Manual Lookup).
    private var manualExpanded: Bool {
        get { manager.manualLookupExpanded }
        set { manager.manualLookupExpanded = newValue }
    }

    private var theme: AfterglowAccent { agAccent(accentRaw) }

    var body: some View {
        ZStack {
            ArtworkBackground(manager: manager)

            VStack(spacing: 14) {
                // Pinned header: artwork, title, artist and status are
                // always visible, inside the 20pt margins, never clipped.
                VStack(spacing: 12) {
                    trackHeader
                        .afterglowConstrained()

                    if manager.progress >= 0 {
                        VStack(spacing: 5) {
                            AGProgressBar(progress: manager.progress, color: theme.color, height: 4)
                            HStack(spacing: 8) {
                                Text(agFormatTime(manager.elapsed))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(AppColors.textMuted)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(agFormatTime(manager.duration))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(AppColors.textMuted)
                                    .lineLimit(1)
                            }
                        }
                        .afterglowConstrained()
                    }
                }
                .padding(.horizontal, AppMetrics.screenPadding)
                .padding(.top, 14)
                .frame(maxWidth: .infinity)

                AGConstrainedScroll(alignment: .leading, spacing: 18, topPadding: 2, bottomPadding: AppMetrics.tabBarClearance) {
                GlassCard {
                    karaokeBlock
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 260)
                        .afterglowConstrained()
                }
                .afterglowConstrained()

                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    Label(syncedPillText, systemImage: "mic.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .allowsTightening(true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.32), in: Capsule())
                        .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
                    Spacer(minLength: 8)
                }
                .afterglowConstrained()

                LyricControlsRow(manager: manager)
                    .afterglowConstrained()

                manualCard
                    .afterglowConstrained()
                }
            }
        }
    }

    private var syncedPillText: String {
        if manager.lyricState == .plain { return "Plain lyrics · not timed" }
        if manager.lyricState == .instrumental { return "Instrumental" }
        return manager.isSyncing ? "Lyrics · Synced" : "Lyrics · Not syncing"
    }

    @ViewBuilder
    private var karaokeBlock: some View {
        switch manager.lyricState {
        case .loading:
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                ProgressView().tint(theme.color)
                Text("Fetching synced lyrics…")
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                Spacer(minLength: 0)
            }

        case .error:
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                Image(systemName: "wifi.exclamationmark")
                    .font(.title)
                    .foregroundStyle(AppColors.statusError)
                Text(manager.currentLine.isEmpty ? "Lyrics couldn't be loaded." : manager.currentLine)
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                retryButton
                Spacer(minLength: 0)
            }

        case .instrumental:
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                EqualizerBars(isPlaying: manager.isPlayingNow, color: theme.color)
                Text(manager.currentLine.isEmpty ? "Instrumental" : manager.currentLine)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                Spacer(minLength: 0)
            }

        case .idle:
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                Image(systemName: "quote.bubble")
                    .font(.title)
                    .foregroundStyle(theme.color)
                Text(manager.currentLine.isEmpty ? "Lyrics will appear here" : manager.currentLine)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                Text("Play a song and start sync, or look one up below.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                Spacer(minLength: 0)
            }

        case .ready, .plain:
            VStack(spacing: 16) {
                Spacer(minLength: 0)

                if !manager.previousLine.isEmpty {
                    Text(manager.previousLine)
                        .font(.system(size: 17, weight: .medium, design: .rounded))
                        .foregroundStyle(AppColors.textMuted)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                        .afterglowWrapped(alignment: .center)
                }

                KaraokeLine(manager: manager, fontSize: 36)
                    .frame(maxWidth: .infinity)
                    .afterglowConstrained()
                    .opacity(manager.isPlayingNow || !manager.isSyncing ? 1 : 0.72)

                Capsule()
                    .fill(theme.gradient)
                    .frame(width: 44, height: 4)

                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(.system(size: 21, weight: .medium, design: .rounded))
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .minimumScaleFactor(0.8)
                        .allowsTightening(true)
                        .afterglowWrapped(alignment: .center)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: manager.nextLine)
                }

                Spacer(minLength: 0)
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
                .foregroundStyle(theme.color)
                .lineLimit(1)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(theme.soft, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Retry fetching lyrics")
    }

    private var trackHeader: some View {
        HStack(spacing: 12) {
            if let data = manager.artworkData, let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 52, height: 52)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.gradient)
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: "music.note")
                            .foregroundStyle(Color.white.opacity(0.9))
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(manager.currentTrack)
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                    .fixedSize(horizontal: false, vertical: true)
                if !manager.currentArtist.isEmpty {
                    Text(manager.currentArtist)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)
            StatusDot(manager: manager)
        }
    }

    private var manualCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        // Toggle the manager flag directly: `manualExpanded`
                        // is a computed struct property, and mutating it
                        // through a captured (immutable) self inside the
                        // Button action does not compile.
                        manager.manualLookupExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        CardIcon(systemName: "magnifyingglass")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Manual Track Lookup")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppColors.textPrimary)
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Fetch lyrics for any song")
                                .font(.caption)
                                .foregroundStyle(AppColors.textMuted)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.textMuted)
                            .rotationEffect(.degrees(manualExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(manualExpanded ? "Collapse manual track lookup" : "Expand manual track lookup")

                if manualExpanded {
                    TextField("Song Title", text: $manualTitle)
                        .glassField()
                        .tint(theme.color)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Song title")
                    TextField("Artist Name", text: $manualArtist)
                        .glassField()
                        .tint(theme.color)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Artist name")
                    Button {
                        haptic()
                        Task {
                            await manager.loadCustomTrack(title: manualTitle, artist: manualArtist)
                        }
                    } label: {
                        Text("Fetch Lyrics")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(theme.gradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(manualTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(manualTitle.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
                    .accessibilityLabel("Fetch lyrics for the entered song")
                }
            }
            .afterglowConstrained()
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
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .allowsTightening(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.32), in: Capsule())
        .overlay(Capsule().strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(manager.isSyncing ? (manager.isPlayingNow ? "Live" : "Paused") : "Ready")
    }
}

// MARK: - Tab 3: Library

struct LibraryTab: View {
    @ObservedObject var manager: NowPlayingManager
    var onPlayed: () -> Void
    @AppStorage(AfterglowPrefs.accent) private var accentRaw = AfterglowAccent.amber.rawValue

    @State private var auth = MPMediaLibrary.authorizationStatus()
    @State private var songs: [MPMediaItem] = []
    @State private var search = ""

    private var theme: AfterglowAccent { agAccent(accentRaw) }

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
                        body: "Verse only reads titles, artists and artwork — nothing leaves your iPhone."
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
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(theme.gradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Allow media access")
                }
                .afterglowConstrained()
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
                    .tint(theme.color)
                    .autocorrectionDisabled()
                    .layoutPriority(1)
                    .accessibilityLabel("Search songs and artists")
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppColors.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )
            .afterglowConstrained()

            if songs.isEmpty {
                Text("No songs found in your library.")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                    .padding(.vertical, 36)
            } else if filtered.isEmpty {
                Text("No matches for “\(search)”.")
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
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
                                        .truncationMode(.tail)
                                        .minimumScaleFactor(0.85)
                                        .allowsTightening(true)
                                    Text(item.artist ?? "")
                                        .font(.caption)
                                        .foregroundStyle(AppColors.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .minimumScaleFactor(0.85)
                                        .allowsTightening(true)
                                }
                                .layoutPriority(1)
                                Spacer(minLength: 8)
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(theme.color)
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play \(item.title ?? "Unknown") by \(item.artist ?? "unknown artist")")

                        Divider()
                            .overlay(Color.white.opacity(0.07))
                            .padding(.leading, 73)
                    }
                }
                .afterglowConstrained()
            }
        }
        .afterglowConstrained()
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
                            .fill(theme.gradient)
                            .frame(width: 52, height: 52)
                            .overlay {
                                Image(systemName: manager.favourites.contains(ref) ? "heart.fill" : "clock.arrow.circlepath")
                                    .foregroundStyle(Color.white.opacity(0.92))
                            }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ref.title)
                                .font(ConceptC.rowTitle)
                                .foregroundStyle(AppColors.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                            Text(ref.artist)
                                .font(.caption)
                                .foregroundStyle(AppColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        Image(systemName: "text.quote")
                            .foregroundStyle(theme.color)
                    }
                    .padding(.vertical, 7)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Load lyrics for \(ref.title) by \(ref.artist)")
            }
        }
        .afterglowConstrained()
    }

    @ViewBuilder
    private func libraryArt(_ item: MPMediaItem) -> some View {
        if let img = item.artwork?.image(at: CGSize(width: 104, height: 104)) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.gradient)
                .frame(width: 52, height: 52)
                .overlay {
                    Image(systemName: "music.note")
                        .foregroundStyle(Color.white.opacity(0.92))
                }
                .accessibilityHidden(true)
        }
    }

    private func guidance(icon: String, title: String, body: String) -> some View {
        GlassCard {
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(theme.color)
                Text(title)
                    .font(ConceptC.rowTitle)
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
                Text(body)
                    .font(.caption)
                    .foregroundStyle(AppColors.textMuted)
                    .multilineTextAlignment(.center)
                    .afterglowWrapped(alignment: .center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .afterglowConstrained()
        }
        .afterglowConstrained()
    }

    private func loadSongs() {
        songs = MPMediaQuery.songs().items ?? []
    }
}

// MARK: - Tab 4: Settings

struct SettingsTab: View {
    @ObservedObject var manager: NowPlayingManager
    @AppStorage(AfterglowPrefs.accent) private var accentRaw = AfterglowAccent.amber.rawValue
    @AppStorage(AfterglowPrefs.lyricScale) private var lyricScale = 1.0
    @AppStorage(AfterglowPrefs.bgIntensity) private var bgIntensity = 0.65
    @AppStorage(AfterglowPrefs.bgBlur) private var bgBlur = 72.0
    @AppStorage(AfterglowPrefs.animations) private var animations = true

    @State private var spotifyBusy = false
    @State private var importing = false
    @State private var importMessage: String?
    @State private var confirmClear = false

    private var theme: AfterglowAccent { agAccent(accentRaw) }

    var body: some View {
        AfterglowScreen(manager: manager, title: "Settings") {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Appearance")
                appearanceCard
            }
            .afterglowConstrained()
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Playback")
                spotifyCard
            }
            .afterglowConstrained()
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Sync")
                syncCard
            }
            .afterglowConstrained()
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Display")
                widgetCard
                drivingCard
            }
            .afterglowConstrained()
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Lyrics")
                importCard
                cacheCard
            }
            .afterglowConstrained()
            aboutCard
                .afterglowConstrained()
        }
    }

    private func cardHeader(icon: String, title: String, trailing: String? = nil,
                            trailingColor: Color = AppColors.textMuted) -> some View {
        HStack(spacing: 12) {
            CardIcon(systemName: icon)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .allowsTightening(true)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(trailingColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
            }
        }
        .afterglowConstrained()
    }

    private func cardBody(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(AppColors.textMuted)
            .afterglowWrapped(alignment: .leading)
    }

    // MARK: Appearance

    private var appearanceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 16) {
                cardHeader(icon: "paintpalette", title: "Accent & Background",
                           trailing: theme.label, trailingColor: theme.color)

                HStack(spacing: 12) {
                    ForEach(AfterglowAccent.allCases) { accent in
                        Button {
                            haptic()
                            withAnimation(.easeInOut(duration: 0.3)) {
                                accentRaw = accent.rawValue
                            }
                        } label: {
                            VStack(spacing: 7) {
                                ZStack {
                                    Circle()
                                        .fill(accent.gradient)
                                        .frame(width: 46, height: 46)
                                        .shadow(color: accent.color.opacity(0.45), radius: 10, y: 4)
                                    if accent == theme {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(Color.white)
                                    }
                                }
                                .overlay {
                                    Circle()
                                        .strokeBorder(accent == theme ? Color.white : Color.white.opacity(0.18),
                                                      lineWidth: accent == theme ? 3 : 1)
                                        .frame(width: 46, height: 46)
                                }
                                Text(accent.label)
                                    .font(.caption.weight(accent == theme ? .semibold : .regular))
                                    .foregroundStyle(accent == theme ? AppColors.textPrimary : AppColors.textMuted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .allowsTightening(true)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(accent.label) accent")
                        .accessibilityAddTraits(accent == theme ? [.isSelected, .isButton] : [.isButton])
                    }
                }
                .afterglowConstrained()

                sliderRow(title: "Lyric size",
                          valueText: "\(Int((lyricScale * 100).rounded()))%",
                          value: $lyricScale, range: 0.8...1.35, step: 0.05)
                sliderRow(title: "Background intensity",
                          valueText: "\(Int((bgIntensity * 100).rounded()))%",
                          value: $bgIntensity, range: 0.2...1.0, step: 0.05)
                sliderRow(title: "Background blur",
                          valueText: "\(Int(bgBlur.rounded()))",
                          value: $bgBlur, range: 30...100, step: 1)

                Toggle(isOn: $animations) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Animations")
                            .font(.subheadline)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                        Text("Aurora motion and transitions")
                            .font(.caption)
                            .foregroundStyle(AppColors.textMuted)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .layoutPriority(1)
                }
                .tint(theme.color)
                .accessibilityLabel("Animations")
            }
            .afterglowConstrained()
        }
    }

    private func sliderRow(title: String, valueText: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>, step: Double) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(valueText)
                    .font(AppFonts.timestamp)
                    .monospacedDigit()
                    .foregroundStyle(theme.color)
                    .lineLimit(1)
            }
            Slider(value: value, in: range, step: step)
                .tint(theme.color)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
        .afterglowConstrained()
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
                            .foregroundStyle(theme.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(theme.soft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(spotifyBusy)
                    .accessibilityLabel(manager.spotifyConnected ? "Disconnect Spotify" : "Connect Spotify")
                }
            }
            .afterglowConstrained()
        }
    }

    // MARK: Sync / widget / driving

    private var syncCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(icon: "metronome", title: "Sync Accuracy")
                Toggle(isOn: $manager.rememberOffsetPerSong) {
                    Text("Remember offset for each song")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                .tint(theme.color)
                Toggle(isOn: $manager.wordKaraokeEnabled) {
                    Text("Word-by-word karaoke when available")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                .tint(theme.color)
                cardBody("Offset is saved per song and reapplied automatically. Word timing only appears on songs whose lyrics include it; otherwise lines sync as normal.")
            }
            .afterglowConstrained()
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
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(theme.gradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open driving mode")
            }
            .afterglowConstrained()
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
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                .tint(theme.color)

                cardBody("The widget and Live Activity always show the current lyric; this adds the preview line beneath it.")
            }
            .afterglowConstrained()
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
                        .foregroundStyle(theme.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(theme.soft, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose an LRC file to import")

                if let msg = importMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(theme.color)
                        .afterglowWrapped(alignment: .leading)
                }
            }
            .afterglowConstrained()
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
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                }
                .afterglowConstrained()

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
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(AppColors.statusError.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Confirm clearing the lyrics cache")
                } else {
                    Button {
                        haptic()
                        confirmClear = true
                    } label: {
                        Text("Clear Cache")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppColors.statusError)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(AppColors.statusError.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear lyrics cache")
                }
            }
            .afterglowConstrained()
        }
    }

    // MARK: About

    private var aboutCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("V E R S E")
                    .font(AppFonts.eyebrow)
                    .tracking(2.4)
                    .foregroundStyle(theme.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                cardBody("Zero-cost build: no paid APIs, accounts or hosting. Lyrics from LRCLIB or your own .lrc files. Sync is sampled from the system player every 0.75 s.")
                cardBody("CarPlay note: this free build shows lyrics through the Live Activity / dashboard widget. A full-screen custom CarPlay app needs Apple's paid developer program and a CarPlay entitlement, and even then Apple only allows its own templates.")
            }
            .afterglowConstrained()
        }
    }
}

// MARK: - Haptics

func haptic() {
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
}
