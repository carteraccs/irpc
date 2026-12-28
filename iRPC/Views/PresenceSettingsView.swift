import SwiftUI
import NowPlayingKit

struct PresenceSettingsView: View {
    let playback: NowPlayingData
    let isPlaying: Bool
    let isPaused: Bool
    let songURL: URL?
    @AppStorage(PresencePreferenceKeys.headerSong) private var headerSong = false
    @AppStorage(PresencePreferenceKeys.albumArtwork) private var albumArtwork = true
    @AppStorage(PresencePreferenceKeys.musicLogo) private var musicLogo = true
    @AppStorage(PresencePreferenceKeys.timestamps) private var timestamps = true
    @AppStorage(PresencePreferenceKeys.paused) private var showPaused = true
    @AppStorage(PresencePreferenceKeys.appleButton) private var appleButton = true
    @AppStorage(PresencePreferenceKeys.irpcButton) private var irpcButton = true

    var body: some View {
        List {
            Section("Preview") {
                if !isPlaying && !isPaused {
                    Text("Play a song to preview its presence.").foregroundStyle(.secondary)
                } else if isPaused && !showPaused {
                    Text("Presence is cleared while playback is paused.").foregroundStyle(.secondary)
                } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PLAYING iRPC").font(.caption.bold()).lineLimit(1)
                    Text("Requested header: \(headerSong ? playback.title : playback.artist)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    HStack(alignment: .top, spacing: 12) {
                        if albumArtwork, let url = playback.artworkURL {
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
                            Text(playback.title).font(.headline).lineLimit(2)
                            Text(isPlaying ? playback.artist : "Paused · \(playback.artist)")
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
                Text("Illustrative preview. The bundled SDK uses Playing and its headers say Discord replaces the requested name with the registered application name. Buttons appear to other Discord users; the music note is a logo placeholder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Header", selection: $headerSong) {
                    Text("Artist").tag(false)
                    Text("Song title").tag(true)
                }
                Toggle("Album artwork", isOn: $albumArtwork)
                Toggle("Apple Music logo", isOn: $musicLogo)
                Toggle("Playback timestamps", isOn: $timestamps)
                Toggle("Show paused activity", isOn: $showPaused)
                Text("The logo requires an asset named apple_music in your Discord application's Rich Presence settings.")
                    .font(.caption).foregroundStyle(.secondary)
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

    @ViewBuilder private var logo: some View {
        if musicLogo {
            Image(systemName: "music.note").font(.caption.bold()).foregroundStyle(.white)
                .padding(5).background(.red, in: Circle()).offset(x: 4, y: 4)
                .accessibilityLabel("Music logo placeholder")
        }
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
