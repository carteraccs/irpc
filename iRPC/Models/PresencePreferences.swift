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
    static let showTitle = "presence.showTitle"
    static let showArtist = "presence.showArtist"
    static let showAlbum = "presence.showAlbum"
    static let activityText = "presence.activityText"
    static let largeText = "presence.largeText"
    static let smallText = "presence.smallText"
    static let listening = "presence.listening"
    static let interval = "presence.interval"
}

struct PresencePreferences: Equatable {
    var headerSong: Bool
    var albumArtwork: Bool
    var musicLogo: Bool
    var timestamps: Bool
    var showPaused: Bool
    var appleButton: Bool
    var irpcButton: Bool
    var showTitle: Bool
    var showArtist: Bool
    var showAlbum: Bool
    var activityText: String
    var largeText: String
    var smallText: String
    var listening: Bool
    var interval: Double
}
