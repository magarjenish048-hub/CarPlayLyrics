import SwiftUI
import UIKit

@main
struct CarPlayLyricsApp: App {
    @StateObject private var manager = NowPlayingManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(manager: manager)
                .background(AppColors.canvas.ignoresSafeArea())
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Spec §9.3: recover lyric sync immediately on foreground
            manager.handleScenePhase(newPhase)
        }
    }
}

struct ContentView: View {
    @ObservedObject var manager: NowPlayingManager

    @State private var manualTitle = ""
    @State private var manualArtist = ""
    @State private var manualExpanded = false
    @State private var spotifyBusy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppMetrics.sectionSpacing) {
                    header
                    heroCard
                    primaryButton
                    offsetControl
                    spotifyCard
                    manualCard
                }
                .padding(AppMetrics.cardPadding)
            }
            .navigationTitle("CarPlay Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppColors.canvas, for: .navigationBar)
        }
    }

    // MARK: - 1. Ambient header: status pill + source badge

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusText)
                    .font(AppFonts.status)
                    .foregroundStyle(statusColor)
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

    private var statusText: String {
        guard manager.isSyncing else { return "Ready" }
        return manager.isPlayingNow ? "Live on CarPlay" : "Paused"
    }

    private var statusColor: Color {
        guard manager.isSyncing else { return AppColors.textMuted }
        return manager.isPlayingNow ? AppColors.accent : AppColors.statusPaused
    }

    // MARK: - 2. Hero lyric preview card with ambient glow

    private var heroCard: some View {
        ZStack {
            AmbientGlow()
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(manager.currentTrack)
                        .font(AppFonts.trackTitle)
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

                Divider().overlay(AppColors.surfaceBorder)

                lyricBody

                if case .error = manager.lyricState {
                    Button {
                        manager.retryLyrics()
                    } label: {
                        Text("Retry")
                            .font(AppFonts.status.weight(.semibold))
                            .foregroundStyle(AppColors.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(AppColors.accentSoft, in: Capsule())
                    }
                }
            }
            .padding(AppMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.cardRadius, style: .continuous)
                    .strokeBorder(AppColors.surfaceBorder, lineWidth: AppMetrics.hairline)
            )
            .opacity(manager.isPlayingNow || !manager.isSyncing ? 1 : 0.75)
        }
        .frame(height: 230)
    }

    @ViewBuilder
    private var lyricBody: some View {
        switch manager.lyricState {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().tint(AppColors.accent).scaleEffect(0.8)
                Text("Fetching synced lyrics...")
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 12)

        case .error:
            Label(manager.currentLine, systemImage: "wifi.exclamationmark")
                .font(AppFonts.companionNext)
                .foregroundStyle(AppColors.statusError)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)

        case .instrumental:
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(AppColors.textMuted)
                Text(manager.currentLine)
                    .font(AppFonts.companionNext)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

        case .idle, .ready:
            VStack(spacing: 10) {
                Text(manager.currentLine)
                    .font(AppFonts.companionActive)
                    .foregroundStyle(AppColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: manager.currentLine)
                if !manager.nextLine.isEmpty {
                    Text(manager.nextLine)
                        .font(AppFonts.companionNext)
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .animation(.easeInOut(duration: 0.25), value: manager.nextLine)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    // MARK: - 3. Primary action bar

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

    // MARK: - 4. Sync offset control (-2.0s ... +2.0s)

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

    // MARK: - Spotify connection card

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
                         ? "Used automatically when Apple Music isn't playing."
                         : "PKCE sign-in - no client secret stored on device.")
                        .font(AppFonts.timestamp)
                        .foregroundStyle(AppColors.textMuted)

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

    // MARK: - 5. Collapsible manual track lookup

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
                        Text("Fetch & Push to Live Activity")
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

    private func haptic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}
