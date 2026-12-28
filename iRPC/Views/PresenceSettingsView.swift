import SwiftUI
import NowPlayingKit

struct PresenceSettingsView: View {
    let playback: NowPlayingData
    let isPlaying: Bool
    let isPaused: Bool
    let songURL: URL?
    let applicationConfiguration: DiscordApplicationConfiguration
    @AppStorage(PresencePreferenceKeys.headerSong) private var headerSong = false
    @AppStorage(PresencePreferenceKeys.albumArtwork) private var albumArtwork = true
    @AppStorage(PresencePreferenceKeys.musicLogo) private var musicLogo = true
    @AppStorage(PresencePreferenceKeys.timestamps) private var timestamps = true
    @AppStorage(PresencePreferenceKeys.paused) private var showPaused = true
    @AppStorage(PresencePreferenceKeys.appleButton) private var appleButton = true
    @AppStorage(PresencePreferenceKeys.irpcButton) private var irpcButton = true
    @AppStorage(PresencePreferenceKeys.showTitle) private var showTitle = true
    @AppStorage(PresencePreferenceKeys.showArtist) private var showArtist = true
    @AppStorage(PresencePreferenceKeys.showAlbum) private var showAlbum = false
    @AppStorage(PresencePreferenceKeys.activityText) private var activityText = ""
    @AppStorage(PresencePreferenceKeys.largeText) private var largeText = ""
    @AppStorage(PresencePreferenceKeys.smallText) private var smallText = ""
    @AppStorage(PresencePreferenceKeys.listening) private var requestListening = false
    @AppStorage(PresencePreferenceKeys.interval) private var updateInterval = 4.0

    var body: some View {
        List {
            Section("Preview") {
                if !isPlaying && !isPaused {
                    Text("Play a song to preview its presence.").foregroundStyle(.secondary)
                } else if isPaused && !showPaused {
                    Text("Presence is cleared while playback is paused.").foregroundStyle(.secondary)
                } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(requestListening ? "LISTENING · requested" : (applicationConfiguration.useCustom ? "DISCORD APPLICATION" : "PLAYING iRPC")).font(.caption.bold()).lineLimit(1)
                    Text("Requested header: \(applicationConfiguration.useCustom && !applicationConfiguration.applicationName.isEmpty ? applicationConfiguration.applicationName : (headerSong ? playback.title : playback.artist))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    HStack(alignment: .top, spacing: 12) {
                        if albumArtwork, let url = previewArtworkURL {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: { Color.secondary.opacity(0.2) }
                            .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .bottomTrailing) { logo }
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.15))
                                .frame(width: 72, height: 72)
                                .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
                                .overlay(alignment: .bottomTrailing) { logo }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(previewDetails).font(.headline).lineLimit(2)
                            Text(previewState)
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            if timestamps && playback.duration.isFinite && playback.duration > 0 {
                                if isPlaying {
                                    ProgressView(value: playback.playbackTime.isFinite ? min(max(playback.playbackTime, 0), playback.duration) : 0, total: playback.duration)
                                }
                                Text("\(time(playback.playbackTime)) / \(time(playback.duration))").font(.caption.monospacedDigit())
                            }
                        }
                    }
                    if appleButton && songURL != nil { previewButton("Listen on Apple Music") }
                    if irpcButton { previewButton("Get iRPC") }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }
                Text("Local preview only; it does not confirm publication on Discord. The bundled SDK may reject Listening and replace the requested name. Buttons appear to other Discord users.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Header", selection: $headerSong) {
                    Text("Artist").tag(false)
                    Text("Song title").tag(true)
                }
                Toggle("Album artwork", isOn: $albumArtwork)
                Toggle("Small image", isOn: $musicLogo)
                Toggle("Playback timestamps", isOn: $timestamps)
                Toggle("Show paused activity", isOn: $showPaused)
                Toggle("Show song title", isOn: $showTitle)
                Toggle("Show artist", isOn: $showArtist)
                Toggle("Show album", isOn: $showAlbum)
                Text("The small image uses the optional URL or asset key configured under Discord Application. The default application does not require an asset.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                DisclosureGroup("Advanced") {
                    TextField("Activity text (optional)", text: $activityText)
                    TextField("Large image text (optional)", text: $largeText)
                    TextField("Small image text (optional)", text: $smallText)
                    Toggle("Request Listening activity", isOn: $requestListening)
                    Stepper("Minimum interval: \(Int(updateInterval.isFinite ? min(60, max(4, updateInterval)) : 4)) seconds", value: $updateInterval, in: 4...60, step: 1)
                    Text("The bundled SDK may reject Listening; iRPC falls back to Playing after that validation error.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Buttons") {
                Toggle("Listen on Apple Music", isOn: $appleButton)
                Toggle("Get iRPC", isOn: $irpcButton)
                if songURL == nil { Text("The Apple Music button appears when the current song provides a direct link.").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Rich Presence")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var previewDetails: String {
        let fields = [activityText, showTitle ? playback.title : ""].filter { !$0.isEmpty }
        return fields.isEmpty ? "Apple Music" : fields.joined(separator: " · ")
    }
    private var previewState: String {
        let fields = [isPaused ? "Paused" : "", showArtist ? playback.artist : "", showAlbum ? (playback.album ?? "") : ""].filter { !$0.isEmpty }
        return fields.isEmpty ? "Apple Music" : fields.joined(separator: " · ")
    }
    private var previewArtworkURL: URL? {
        if applicationConfiguration.useCustom && !applicationConfiguration.largeImage.isEmpty {
            let url = URL(string: applicationConfiguration.largeImage)
            return url?.scheme?.lowercased() == "https" ? url : nil
        }
        if let artwork = playback.artworkURL { return artwork }
        let fallback = URL(string: applicationConfiguration.fallbackImage)
        return fallback?.scheme?.lowercased() == "https" ? fallback : nil
    }
    @ViewBuilder private var logo: some View {
        if musicLogo && applicationConfiguration.useCustom && !applicationConfiguration.smallImage.isEmpty {
            if let url = URL(string: applicationConfiguration.smallImage), url.scheme?.lowercased() == "https" {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill().frame(width: 24, height: 24).clipShape(Circle())
                    } else { logoPlaceholder }
                }.offset(x: 4, y: 4)
            } else { logoPlaceholder.offset(x: 4, y: 4) }
        }
    }
    private var logoPlaceholder: some View {
        Image(systemName: "music.note").font(.caption.bold()).foregroundStyle(.white)
            .padding(5).background(.red, in: Circle()).accessibilityLabel("Small image placeholder")
    }
    private func previewButton(_ title: String) -> some View {
        Text(title).font(.caption.bold()).frame(maxWidth: .infinity).padding(7)
            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
    }
    private func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let value = Int(max(0, min(seconds, 86400)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
