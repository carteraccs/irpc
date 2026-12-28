//
//  ContentView.swift
//  iRPC
//
//  Created by Adrian Castro on 8/5/25.
//

import Combine
import DiscordSocialKit
import NowPlayingKit
import SwiftData
import SwiftUI
import MusicKit
import MusadoraKit

struct ContentView: View {
    @State private var nowPlaying = NowPlayingData(id: "", title: "Loading...", artist: "")
    @State private var artworkLookupTask: Task<Void, Never>?
    @State private var artworkLookupKey = ""
    @State private var artworkRetryAt: Date?
    @State private var resolvedArtworkURL: URL?
    @State private var lastPlayed: Song?
    @State private var isShowingLastPlayed = false
    @State private var isAuthorized = false
    @State private var isLoading = true
    @State private var isAuthenticating = false
    @State private var userEnabledRPC = false
    @State private var showRPCToggle = false
    @StateObject private var discordSession = DiscordSession()
    @State private var applicationConfiguration = DiscordApplicationConfiguration.load()
    private var discord: DiscordManager { discordSession.manager }
    private let manager = NowPlayingManager.shared
    @State private var lastUpdateTime: TimeInterval = 0
    private let updateInterval: TimeInterval = 1
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var isMusicCurrentlyPlaying = false
    @State private var toggleRefreshTrigger = UUID()
    @State private var playbackSubscription: AnyCancellable?
    @State private var onAppearExecuted = false
    @State private var connectionCheckTimer: AnyCancellable?
    @State private var forceConnectionRefresh = UUID()
    @State private var playbackRevision = 0
    @AppStorage(PresencePreferenceKeys.headerSong) private var headerSong = false
    @AppStorage(PresencePreferenceKeys.albumArtwork) private var showAlbumArtwork = true
    @AppStorage(PresencePreferenceKeys.musicLogo) private var showMusicLogo = true
    @AppStorage(PresencePreferenceKeys.timestamps) private var showTimestamps = true
    @AppStorage(PresencePreferenceKeys.paused) private var showPausedPresence = true
    @AppStorage(PresencePreferenceKeys.appleButton) private var showAppleButton = true
    @AppStorage(PresencePreferenceKeys.irpcButton) private var showIRPCButton = true
    @AppStorage(PresencePreferenceKeys.showTitle) private var showTitle = true
    @AppStorage(PresencePreferenceKeys.showArtist) private var showArtist = true
    @AppStorage(PresencePreferenceKeys.showAlbum) private var showAlbum = false
    @AppStorage(PresencePreferenceKeys.activityText) private var activityText = ""
    @AppStorage(PresencePreferenceKeys.largeText) private var largeText = ""
    @AppStorage(PresencePreferenceKeys.smallText) private var smallText = ""
    @AppStorage(PresencePreferenceKeys.listening) private var requestListening = false
    @AppStorage(PresencePreferenceKeys.interval) private var updateIntervalPreference = 4.0

    private var presencePreferences: PresencePreferences {
        PresencePreferences(headerSong: headerSong, albumArtwork: showAlbumArtwork,
            musicLogo: showMusicLogo, timestamps: showTimestamps, showPaused: showPausedPresence,
            appleButton: showAppleButton, irpcButton: showIRPCButton, showTitle: showTitle,
            showArtist: showArtist, showAlbum: showAlbum, activityText: activityText,
            largeText: largeText, smallText: smallText, listening: requestListening, interval: updateIntervalPreference)
    }

    private func songURL(for playback: NowPlayingData) -> URL? {
        guard let item = SystemMusicPlayer.shared.queue.currentEntry?.item else { return nil }
        if case .song(let song) = item, song.id.rawValue == playback.id,
           let url = song.url, url.scheme?.lowercased() == "https", url.host?.lowercased() == "music.apple.com",
           url.user == nil, url.password == nil, url.fragment == nil, url.absoluteString.utf8.count <= 512,
           url.pathComponents.contains(where: { $0 == "album" || $0 == "song" }) {
            return url
        }
        return nil
    }

    // Direct state tracking to force UI updates
    @State private var isDiscordAuthenticated = false
    @State private var isDiscordReady = false
    @State private var discordUsername: String? = nil
    @State private var showDebugInfo = false  // Set to true to show debug info in UI

    private var timer: Publishers.Autoconnect<Timer.TimerPublisher> {
        Timer.publish(every: updateInterval, on: .main, in: .common).autoconnect()
    }

    enum ConnectionState: Equatable {
        case connecting
        case authenticating
        case connected(username: String?)
        case failed(error: String?)
        case disconnected

        static func == (lhs: ConnectionState, rhs: ConnectionState) -> Bool {
            switch (lhs, rhs) {
            case (.connecting, .connecting):
                return true
            case (.authenticating, .authenticating):
                return true
            case (.connected(let lhsUsername), .connected(let rhsUsername)):
                return lhsUsername == rhsUsername
            case (.failed(let lhsError), .failed(let rhsError)):
                return lhsError == rhsError
            case (.disconnected, .disconnected):
                return true
            default:
                return false
            }
        }
    }

    private var connectionState: ConnectionState {
        if discord.isAuthorizing || isAuthenticating || isLoading {
            return .connecting
        } else if isDiscordAuthenticated {  // Use our tracked state
            if isDiscordReady {  // Use our tracked state
                return .connected(username: discordUsername)
            } else {
                return .connecting
            }
        } else if let error = discord.errorMessage {
            return .failed(error: error)
        } else {
            return .disconnected
        }
    }

    private var shouldShowRPCToggle: Bool {
        discord.isAuthenticated && discord.isReady && (manager.isPlaying || userEnabledRPC)
    }

    var body: some View {
        NavigationStack {
            List {
                if !isAuthorized {
                    Section {
                        AuthorizationView(requestAuthorization: requestAuthorization)
                    }
                } else {
                    NowPlayingView(
                        nowPlaying: nowPlaying,
                        manager: manager,
                        isLastPlayed: isShowingLastPlayed
                    )
                }

                Section {
                    VStack(spacing: 8) {
                        HStack {
                            Image("DiscordLogo")
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 24, height: 24)

                            ConnectionStatusView(
                                isAuthenticated: isDiscordAuthenticated,
                                isReady: isDiscordReady,
                                username: discordUsername
                            )

                            Spacer()
                        }

                        // Debug info to show what's happening
                        if showDebugInfo {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Auth: \(discord.isAuthenticated ? "✅" : "❌")")
                                    Text("Ready: \(discord.isReady ? "✅" : "❌")")
                                    Text("User: \(discord.username ?? "none")")
                                }
                                .font(.caption)
                                .padding(6)
                                .background(Color.gray.opacity(0.2))
                                .cornerRadius(6)
                                Spacer()
                            }
                        }
                    }

                    if shouldShowRPCToggle {
                        Toggle("Enable Rich Presence", isOn: $userEnabledRPC)
                            .onChange(of: userEnabledRPC) { _, isEnabled in
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    handleUserToggleRPC(enabled: isEnabled)
                                }
                            }
                            .id("toggle-\(toggleRefreshTrigger)")
                    }
                } header: {
                    Text("Discord Status")
                } footer: {
                    ConnectionFooterView(
                        isAuthenticated: isDiscordAuthenticated,
                        isReady: isDiscordReady,
                        isPlaying: manager.isPlaying,
                        showRPCToggle: shouldShowRPCToggle,
                        userEnabledRPC: userEnabledRPC
                    )
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("iRPC")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        DiscordSettingsView(
                            discord: discord,
                            isAuthenticating: $isAuthenticating,
                            nowPlaying: nowPlaying,
                            isPlaying: manager.isPlaying,
                            isPaused: SystemMusicPlayer.shared.state.playbackStatus == .paused,
                            songURL: songURL(for: nowPlaying),
                            applicationConfiguration: applicationConfiguration,
                            applyApplicationConfiguration: applyApplicationConfiguration,
                            refreshPresence: {
                                Task { await updateNowPlaying(); discord.requestPresenceRefresh() }
                            }
                        )
                        .id(discordSession.applicationID)
                    } label: {
                        Label("Discord Settings", systemImage: "gear")
                    }
                }
            }
        }
        .onChange(of: manager.isPlaying) { _, newValue in
            playbackRevision += 1
            Diagnostics.shared.log(.info, newValue ? "Playback started" : "Playback stopped")
            print("🎵 Music playing state changed: \(newValue)")
            if !newValue && userEnabledRPC && discord.isAuthenticated { discord.clearPlayback() }
            handleMusicPlaybackStateChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: SystemMusicPlayer.playbackStateDidChangeNotification)) { _ in
            print("🎵📣 System Music Player state changed!")
            handleMusicPlaybackStateChange()
        }
        .task(id: "initializeMusic") {
            if isAuthorized {
                // Immediately try to show music content regardless of Discord status
                print("🎵 Initializing music display")
                await updateNowPlaying(forceRefresh: true)
            }
        }
        .task(priority: .high) {
            _ = Diagnostics.shared
            isLoading = true
            await MainActor.run {
                discord.setModelContext(modelContext)
            }

            let hasExistingToken = discord.hasStoredToken()
            if hasExistingToken {
                isAuthenticating = true
                await discord.setupWithExistingToken()
            } else {
                Diagnostics.shared.authenticationRecovery = "Connect Discord to authorize this application"
            }
            isLoading = false
        }
        .task {
            await requestAuthorization()
            if isAuthorized {
                print("🎵 Music access authorized")
                await updateNowPlaying(forceRefresh: true)
            }
        }
        .onReceive(SystemMusicPlayer.shared.queue.objectWillChange) { _ in
            guard isAuthorized else { return }
            playbackRevision += 1
            Task { @MainActor in
                await Task.yield()
                if manager.isPlaying { await updatePlaybackTime() }
                else { await updateNowPlaying() }
            }
        }
        .onReceive(SystemMusicPlayer.shared.state.objectWillChange) { _ in
            playbackRevision += 1
            Task { @MainActor in
                await Task.yield()
                handleMusicPlaybackStateChange()
            }
        }
        .onChange(of: presencePreferences) { _, _ in
            if userEnabledRPC { Task { await updateNowPlaying() } }
        }
        .onReceive(timer) { _ in
            guard isAuthorized && scenePhase == .active else { return }
            Task {
                if manager.isPlaying { await updatePlaybackTime() }
                else if userEnabledRPC && showPausedPresence && SystemMusicPlayer.shared.state.playbackStatus == .paused {
                    await updateNowPlaying()
                }
            }
        }
        .onAppear {
            if !onAppearExecuted {
                onAppearExecuted = true
                DispatchQueue.main.async {
                    let isPlaying = manager.isPlaying
                    print("📱 Initial music state: \(isPlaying)")

                    withAnimation(.easeInOut(duration: 0.3)) {
                        showRPCToggle = discord.isAuthenticated &&
                                        discord.isReady &&
                                        (isPlaying || userEnabledRPC)
                    }

                    setupMusicStatusObservers()
                    updateTrackedDiscordState()
                }
            }
            handleMusicPlaybackStateChange()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && isAuthorized { Task { await updateNowPlaying() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("IRPCArtworkCacheCleared"))) { _ in
            artworkLookupTask?.cancel()
            discord.clearRejectedImages()
            artworkLookupTask = nil
            artworkLookupKey = ""
            artworkRetryAt = nil
            resolvedArtworkURL = nil
            if manager.isPlaying { Task { await updatePlaybackTime() } }
        }
        .onReceive(discord.objectWillChange) { _ in
            // Published properties emit before mutation; read them on the next run loop.
            DispatchQueue.main.async {
                updateTrackedDiscordState()
                if discord.errorMessage != nil && !discord.isAuthorizing { isAuthenticating = false }
            }
        }
        .onChange(of: discord.isReady) { _, ready in
            if ready { isAuthenticating = false }
            if ready && userEnabledRPC { Task { await updateNowPlaying() } }
        }
    }
    
    private func setupMusicStatusObservers() {
        // Cancel any existing subscription
        playbackSubscription?.cancel()

        playbackSubscription = manager.playbackStatePublisher
            .receive(on: RunLoop.main)
            .sink { isPlaying in
                print("🎹 Playback state publisher update: \(isPlaying)")
                self.isMusicCurrentlyPlaying = isPlaying
                self.handleMusicPlaybackStateChange()
            }

        print("🎧 Music status observers setup complete")
    }

    private func updateTrackedDiscordState() {
        // Directly update our state variables from Discord
        let authenticated = discord.isAuthenticated
        let ready = discord.isReady
        let username = discord.username
        
        // Only update UI if values have changed
        if isDiscordAuthenticated != authenticated || 
           isDiscordReady != ready ||
           discordUsername != username {
            
            print("🔄 Discord state changed: Auth=\(authenticated) Ready=\(ready) User=\(username ?? "none")")
            
            // Update our tracked state
            isDiscordAuthenticated = authenticated
            isDiscordReady = ready
            discordUsername = username
            
            // Force UI refresh
            forceConnectionRefresh = UUID()
        }
    }

    private func handleMusicPlaybackStateChange() {
        let isCurrentlyPlaying = manager.isPlaying

        print("🎮 Handling music state change: \(isCurrentlyPlaying ? "playing" : "paused")")

        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.3)) {
                let shouldShow = self.discord.isAuthenticated &&
                                self.discord.isReady &&
                                (isCurrentlyPlaying || self.userEnabledRPC)

                self.showRPCToggle = shouldShow
                self.toggleRefreshTrigger = UUID()
            }

            let status = SystemMusicPlayer.shared.state.playbackStatus
            if status != .playing && status != .paused && self.userEnabledRPC && self.discord.isAuthenticated {
                self.discord.clearPlayback()
            }
            Task { await self.updateNowPlaying() }
        }
    }

    private func updateToggleVisibility() {
        let shouldShow = shouldShowRPCToggle
        if showRPCToggle != shouldShow {
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: 0.3)) {
                    self.showRPCToggle = shouldShow
                }
            }
        }
    }

    private func forceShowToggle() {
        guard discord.isAuthenticated && discord.isReady else {
            print("⚠️ Cannot show toggle - Discord not ready/authenticated")
            return
        }

        DispatchQueue.main.async {
            withAnimation(.easeInOut) {
                self.showRPCToggle = true
                print("🎯 Forcing toggle visibility to true")
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                withAnimation(.easeInOut) {
                    self.showRPCToggle = true
                }
            }
        }
    }

    private func checkMusicPlaybackState() {
        let isPlaying = manager.isPlaying

        print("🔎 Checking music state: \(isPlaying ? "playing" : "not playing")")

        let shouldShow = discord.isAuthenticated && discord.isReady && (isPlaying || userEnabledRPC)

        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.3)) {
                self.showRPCToggle = shouldShow

                if isPlaying && shouldShow && self.userEnabledRPC {
                    Task { await self.updateDiscordWithCurrentSong() }
                }
            }
        }
    }

    private func updateNowPlaying(forceRefresh: Bool = false) async {
        // Skip if we're not authorized yet
        guard isAuthorized else {
            print("⚠️ Music not authorized yet, skipping updateNowPlaying")
            return
        }
        
        let revision = playbackRevision
        // MusicKit retains the current queue item while paused. Do not query
        // history or leave a running Discord timer for that state.
        if !manager.isPlaying && SystemMusicPlayer.shared.state.playbackStatus == .paused {
            do {
                let paused = try await currentPlaybackWithArtwork()
                guard revision == playbackRevision && !manager.isPlaying &&
                        SystemMusicPlayer.shared.state.playbackStatus == .paused else { return }
                isShowingLastPlayed = false
                nowPlaying = paused
                if userEnabledRPC && discord.isAuthenticated && discord.isReady {
                    if showPausedPresence { updateDiscordDirectly(with: paused, paused: true) }
                    else { discord.clearPlayback() }
                }
            } catch {
                guard revision == playbackRevision && !manager.isPlaying &&
                        SystemMusicPlayer.shared.state.playbackStatus == .paused else { return }
                if userEnabledRPC && discord.isAuthenticated { discord.clearPlayback() }
            }
            return
        }
        // Check if music is playing first
        if !manager.isPlaying {
            // Not playing, so attempt to show the last played song
            do {
                let recentSongs = try await MHistory.recentlyPlayedSongs(limit: 1)
                guard revision == playbackRevision && !manager.isPlaying else { return }
                if let lastSong = recentSongs.first {
                    await MainActor.run {
                        print("🎵 No active playback, showing last played: \(lastSong.title)")
                        lastPlayed = lastSong
                        isShowingLastPlayed = true
                        
                        // Update nowPlaying with last played info
                        nowPlaying = NowPlayingData(
                            id: lastSong.id.rawValue,
                            title: lastSong.title,
                            artist: lastSong.artistName,
                            album: lastSong.albumTitle,
                            artworkURL: lastSong.artwork?.url(width: 300, height: 300),
                            playbackTime: 0,
                            duration: lastSong.duration ?? 0
                        )
                        
                        // Only update Discord presence if specifically enabled
                        if userEnabledRPC && discord.isAuthenticated && discord.isReady {
                            discord.clearPlayback()
                        }
                    }
                } else {
                    await showNoSongPlaying()
                }
            } catch {
                print("⚠️ Failed to get recently played: \(error.localizedDescription)")
                guard revision == playbackRevision && !manager.isPlaying else { return }
                await showNoSongPlaying()
            }
            return
        }
        
        // Music is actively playing, get current playback
        do {
            let newPlayback = try await currentPlaybackWithArtwork()
            guard revision == playbackRevision && manager.isPlaying else { return }
            await MainActor.run {
                isShowingLastPlayed = false
                nowPlaying = newPlayback
                print("🎵 Now Playing updated: \(newPlayback.title)")

                // Only update Discord if specifically enabled
                if userEnabledRPC && discord.isAuthenticated && discord.isReady {
                    updateDiscordDirectly(with: newPlayback)
                }

                // Always update toggle visibility based on current state
                updateToggleVisibility()
            }
        } catch {
            print("⚠️ Error getting now playing: \(error.localizedDescription)")
            // Keep the last known state during a transient playback read failure.
        }
    }
    
    private func showNoSongPlaying() async {
        await MainActor.run {
            isShowingLastPlayed = false
            nowPlaying = NowPlayingData(id: "", title: "No song playing", artist: "")
            
            if userEnabledRPC && discord.isAuthenticated {
                discord.clearPlayback()
            }
        }
    }

    @MainActor
    private func currentPlaybackWithArtwork() async throws -> NowPlayingData {
        let playback = try await manager.getCurrentPlayback()
        let key = playback.id + "|" + playback.title + "|" + playback.artist
        if artworkLookupKey != key {
            artworkLookupTask?.cancel()
            artworkLookupKey = key
            resolvedArtworkURL = nil
            artworkLookupTask = nil
            artworkRetryAt = nil
        }
        if userEnabledRPC && showAlbumArtwork && artworkLookupTask == nil && resolvedArtworkURL == nil &&
                    (artworkRetryAt == nil || artworkRetryAt! <= Date()) &&
                    !playback.title.isEmpty && !playback.artist.isEmpty {
            var nativeArtwork = playback.artworkURL
            if let entry = SystemMusicPlayer.shared.queue.currentEntry, let item = entry.item,
               case .song(let song) = item, song.id.rawValue == playback.id {
                nativeArtwork = entry.artwork?.url(width: 600, height: 600) ?? nativeArtwork
            }
            let candidateArtwork = nativeArtwork
            artworkLookupTask = Task { @MainActor in
                let resolution = await ArtworkLookup.shared.resolvedArtwork(native: candidateArtwork, title: playback.title, artist: playback.artist)
                guard !Task.isCancelled, artworkLookupKey == key else { return }
                let url = resolution.url
                Diagnostics.shared.artworkSource = resolution.source
                resolvedArtworkURL = url
                if url == nil {
                    artworkRetryAt = Date().addingTimeInterval(120)
                    artworkLookupTask = nil
                }
                if url != nil && manager.isPlaying {
                    await updatePlaybackTime()
                }
            }
        }
        return NowPlayingData(
            id: playback.id, title: playback.title, artist: playback.artist,
            album: playback.album, artworkURL: playback.artworkURL ?? resolvedArtworkURL,
            playbackTime: playback.playbackTime, duration: playback.duration
        )
    }

    private func updateDiscordDirectly(with playback: NowPlayingData, paused: Bool = false) {
        if let until = Diagnostics.shared.testUntil, until > Date() { return }
        let currentKey = playback.id + "|" + playback.title + "|" + playback.artist
        let discordArtwork = showAlbumArtwork && currentKey == artworkLookupKey ? resolvedArtworkURL : nil
        discord.setImageConfiguration(
            large: showAlbumArtwork && applicationConfiguration.useCustom ? applicationConfiguration.largeImage : "",
            small: applicationConfiguration.useCustom ? applicationConfiguration.smallImage : "",
            fallback: showAlbumArtwork ? applicationConfiguration.fallbackImage : "")
        discord.setApplicationDisplayName(applicationConfiguration.useCustom ? applicationConfiguration.applicationName : "")
        discord.setPresenceExtras(showTitle: showTitle, showArtist: showArtist, showAlbum: showAlbum,
            album: playback.album ?? "", activityText: activityText, largeText: largeText, smallText: smallText,
            listening: requestListening, interval: updateIntervalPreference)
        if showAlbumArtwork && applicationConfiguration.useCustom && !applicationConfiguration.largeImage.isEmpty {
            if Diagnostics.shared.artworkSource != "Configured custom image" { Diagnostics.shared.artworkSource = "Configured custom image" }
        } else if showAlbumArtwork && discordArtwork == nil && !applicationConfiguration.fallbackImage.isEmpty {
            if Diagnostics.shared.artworkSource != "Configured fallback image" { Diagnostics.shared.artworkSource = "Configured fallback image" }
        }
        discord.setPresencePresentation(headerSong: headerSong, logo: showMusicLogo,
            timestamps: showTimestamps, appleButton: showAppleButton, irpcButton: showIRPCButton,
            songURL: songURL(for: playback), paused: paused)
        let requestedType = requestListening ? "Listening" : "Playing"
        if Diagnostics.shared.requestedActivityType != requestedType { Diagnostics.shared.requestedActivityType = requestedType }
        let hasLargeCandidate = discordArtwork != nil || (showAlbumArtwork &&
            ((applicationConfiguration.useCustom && !applicationConfiguration.largeImage.isEmpty) || !applicationConfiguration.fallbackImage.isEmpty))
        Diagnostics.shared.capture(title: playback.title, artist: playback.artist, duration: playback.duration,
            position: playback.playbackTime, hasArtwork: hasLargeCandidate, activityType: requestListening ? "Listening (requested)" : "Playing", paused: paused,
            headerSong: headerSong, timestamps: showTimestamps, musicLogo: showMusicLogo && applicationConfiguration.useCustom && !applicationConfiguration.smallImage.isEmpty,
            appleButton: showAppleButton && songURL(for: playback) != nil, irpcButton: showIRPCButton,
            customName: applicationConfiguration.useCustom && !applicationConfiguration.applicationName.isEmpty,
            showTitle: showTitle, showArtist: showArtist, showAlbum: showAlbum, hasCustomText: !activityText.isEmpty)
        discord.updateCurrentPlayback(
            id: playback.id,
            title: playback.title,
            artist: playback.artist,
            duration: playback.duration,
            currentTime: playback.playbackTime,
            artworkURL: discordArtwork
        )
    }

    private func updatePlaybackTime() async {
        guard manager.isPlaying else { return }
        let revision = playbackRevision
        do {
            let current = try await currentPlaybackWithArtwork()
            guard revision == playbackRevision && manager.isPlaying else { return }
            await MainActor.run {
                nowPlaying = current

                if userEnabledRPC && discord.isAuthenticated && discord.isReady && manager.isPlaying {
                    updateDiscordDirectly(with: current)
                }
            }
        } catch {
        }
    }

    private func updateDiscordWithCurrentSong() async {
        do {
            guard manager.isPlaying else {
                print("⚠️ Not updating Discord - music not playing")
                return
            }

            let revision = playbackRevision
            let current = try await currentPlaybackWithArtwork()
            guard revision == playbackRevision else { return }
            await MainActor.run {
                guard userEnabledRPC && discord.isReady && manager.isPlaying else { return }
                print("🎮 Updating Discord with: \(current.title)")
                updateDiscordDirectly(with: current)
            }
        } catch {
            print("⚠️ Failed to update Discord: \(error.localizedDescription)")
        }
    }

    private func handleUserToggleRPC(enabled: Bool) {
        print("🎮 User toggled Discord RPC: \(enabled ? "ON" : "OFF")")

        if enabled {
            discord.startPresenceUpdates()
            Task { await updateNowPlaying() }
        } else {
            discord.stopPresenceUpdates()
        }
    }

    private func requestAuthorization() async {
        let status = await manager.authorize()
        isAuthorized = status == .authorized
        Diagnostics.shared.log(isAuthorized ? .info : .warning, isAuthorized ? "Music access authorized" : "Music access unavailable")
    }

    private func applyApplicationConfiguration(_ configuration: DiscordApplicationConfiguration) {
        applicationConfiguration = configuration
        if let next = discordSession.switchApplication(to: configuration.activeApplicationID, context: modelContext) {
            isAuthenticating = false
            if userEnabledRPC { next.startPresenceUpdates() }
            updateTrackedDiscordState()
            if next.hasStoredToken() { Task { await next.setupWithExistingToken() } }
            else { Diagnostics.shared.authenticationRecovery = "Connect Discord to authorize this application" }
        } else if userEnabledRPC {
            Task { await updateNowPlaying() }
        }
    }

}

extension View {
    fileprivate func formatTime(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
