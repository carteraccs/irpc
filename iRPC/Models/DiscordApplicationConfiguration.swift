import Foundation

/// Public application configuration only. OAuth credentials remain in the SDK store.
struct DiscordApplicationConfiguration: Codable, Equatable {
    static let defaultApplicationID: UInt64 = 1_370_062_110_272_520_313
    private static let key = "discord.application.configuration.v1"
    var useCustom = false
    var applicationID = ""
    var applicationName = ""
    var largeImage = ""
    var smallImage = ""
    var fallbackImage = ""

    static func requiresSwitch(from current: UInt64, to next: UInt64) -> Bool { current != next }

    var activeApplicationID: UInt64 {
        useCustom ? (UInt64(applicationID) ?? Self.defaultApplicationID) : Self.defaultApplicationID
    }

    static func validImage(_ input: String) -> Bool {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return true }
        guard value.utf8.count <= 256 else { return false }
        if value.lowercased().hasPrefix("https://") {
            guard let url = URL(string: value), url.scheme?.lowercased() == "https",
                  url.host?.isEmpty == false, url.user == nil, url.password == nil, url.fragment == nil,
                  !(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).contains(where: {
                      ["token", "access_token", "auth", "authorization", "password", "secret", "signature", "sig", "key", "api_key"].contains($0.name.lowercased())
                  }) else { return false }
            return true
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    var validationError: String? {
        if useCustom {
            guard (17...20).contains(applicationID.count), applicationID.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = UInt64(applicationID), value > 0 else { return "Enter a valid Discord application ID (17–20 digits)." }
        }
        guard applicationName.utf8.count <= 128 else { return "Application name must be at most 128 UTF-8 bytes." }
        guard Self.validImage(largeImage), Self.validImage(smallImage), Self.validImage(fallbackImage) else {
            return "Images must be HTTPS URLs without credentials or lowercase Discord asset keys."
        }
        return nil
    }

    func save(to defaults: UserDefaults = .standard) throws {
        if let message = validationError { throw ConfigurationError(message: message) }
        defaults.set(try JSONEncoder().encode(self), forKey: Self.key)
    }
    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key), let config = try? JSONDecoder().decode(Self.self, from: data),
              config.validationError == nil else { return Self() }
        return config
    }
    struct ConfigurationError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
