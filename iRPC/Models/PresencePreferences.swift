import Foundation

/// Keys are shared by the settings screen and the playback coordinator.
enum PresencePreferenceKeys {
    static let headerSong = "presence.headerSong"
    static let albumArtwork = "presence.albumArtwork"
    static let musicLogo = "presence.musicLogo"
    static let timestamps = "presence.timestamps"
    static let paused = "presence.showPaused"
    static let appleButton = "presence.appleButton"
    static let irpcButton = "presence.irpcButton"
}

struct PresencePreferences: Equatable {
    var headerSong: Bool
    var albumArtwork: Bool
    var musicLogo: Bool
    var timestamps: Bool
    var showPaused: Bool
    var appleButton: Bool
    var irpcButton: Bool
}
