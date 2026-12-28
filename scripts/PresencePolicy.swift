import Foundation

// Pure policy shared by the SDK wrapper and its portable tests.
struct IRPCPresencePolicy {
    static func activityText(_ value: String, minimumBytes: Int = 0, maximumBytes: Int = 128) -> String {
        var result = ""
        for character in value {
            let part = String(character)
            if result.utf8.count + part.utf8.count > maximumBytes { break }
            result.append(character)
        }
        while result.utf8.count < minimumBytes { result.append(" ") }
        return result
    }

    static func estimatedPosition(position: Double, duration: Double, elapsed: Double, paused: Bool) -> Double {
        guard position.isFinite else { return 0 }
        let advance = !paused && elapsed.isFinite ? max(0, elapsed) : 0
        let result = max(0, position + advance)
        return duration.isFinite && duration > 0 ? min(result, duration) : result
    }

    static func timestampBounds(now: Double, position: Double, duration: Double, paused: Bool, enabled: Bool) -> (start: UInt64, end: UInt64)? {
        guard enabled, !paused, now.isFinite, now > 0, duration.isFinite,
              duration > 0, duration < 86400, position.isFinite else { return nil }
        let start = max(0, now - min(max(position, 0), duration))
        return (UInt64(start * 1000), UInt64((start + duration) * 1000))
    }

    static func pausedState(artist: String, position: Double, duration: Double, showTime: Bool) -> String {
        guard showTime, position.isFinite, duration.isFinite, duration > 0, duration < 86400 else {
            return "Paused · \(artist)"
        }
        func time(_ seconds: Double) -> String {
            let value = Int(max(0, min(seconds, 86400)))
            return String(format: "%d:%02d", value / 60, value % 60)
        }
        return "Paused \(time(min(max(position, 0), duration)))/\(time(duration)) · \(artist)"
    }

    static func appleMusicSongURL(_ url: URL?) -> URL? {
        guard let url = url, url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "music.apple.com", url.user == nil, url.password == nil,
              url.fragment == nil, url.pathComponents.contains(where: { $0 == "album" || $0 == "song" }),
              url.absoluteString.utf8.count <= 512 else { return nil }
        return url
    }

    enum ImageRecovery: Equatable { case none, small, large, both }

    static func imageReference(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 256 else { return nil }
        if text.lowercased().hasPrefix("https://") {
            guard let url = URL(string: text), url.scheme?.lowercased() == "https",
                  url.host?.isEmpty == false, url.user == nil, url.password == nil, url.fragment == nil,
                  !(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).contains(where: {
                      ["token", "access_token", "auth", "authorization", "password", "secret", "signature", "sig", "key", "api_key"].contains($0.name.lowercased())
                  }) else { return nil }
            return url.absoluteString
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        return text.unicodeScalars.allSatisfy { allowed.contains($0) } ? text : nil
    }

    static func imageCandidate(custom: String?, album: String?, fallback: String?, rejected: Set<String>) -> String? {
        [custom, album, fallback].compactMap { $0 }.first { !rejected.contains($0) }
    }

    static func requiresReauthorization(retryable: Bool) -> Bool { !retryable }

    static func shouldFallbackListening(errorType: Int, description: String, requested: Bool, diagnostic: Bool, alreadyFallback: Bool) -> Bool {
        errorType == 6 && requested && !diagnostic && !alreadyFallback && description.lowercased().contains("activity type")
    }

    static func imageRecovery(errorType: Int, description: String, hasLarge: Bool, hasSmall: Bool) -> ImageRecovery {
        guard errorType == 6 else { return .none }
        let error = description.lowercased()
        guard error.contains("image") || error.contains("asset") else { return .none }
        if error.contains("small") { return hasSmall ? .small : .none }
        if error.contains("large") { return hasLarge ? .large : .none }
        if hasLarge && hasSmall { return .both }
        if hasSmall { return .small }
        if hasLarge { return .large }
        return .none
    }

    static func tokenBelongs(tokenID: String, applicationID: UInt64) -> Bool {
        if tokenID.hasPrefix("app:") { return tokenID.hasPrefix("app:\(applicationID):") }
        // Pre-existing unscoped tokens belong only to iRPC's original application.
        return applicationID == 1_370_062_110_272_520_313
    }

    static func shouldRetryPresence(retryable: Bool, running: Bool, hasPlayback: Bool) -> Bool {
        retryable && running && hasPlayback
    }

    static func shouldReconnect(pending: Bool, authorizing: Bool, sdkManaged: Bool, hasToken: Bool) -> Bool {
        !pending && !authorizing && !sdkManaged && hasToken
    }

    static func retryDelay(attempt: Int, retryAfter: Double, jitter: Double) -> Double {
        let serverDelay = retryAfter.isFinite ? max(0, retryAfter) : 0
        let exponential = min(300.0, pow(2.0, Double(min(max(attempt, 0), 8))))
        return max(serverDelay, exponential) + max(0, min(jitter, 1))
    }

    static func shouldSend(lastSentAt: Double, now: Double, changed: Bool,
                           previousPosition: Double, position: Double, paused: Bool = false, minimumInterval: Double = 4) -> Bool {
        guard lastSentAt > 0 else { return true }
        let elapsed = max(0, now - lastSentAt)
        let interval = minimumInterval.isFinite ? min(60, max(4, minimumInterval)) : 4
        if paused {
            let seeked = position.isFinite && previousPosition.isFinite && abs(position - previousPosition) > 1
            return elapsed >= interval && (changed || seeked)
        }
        let seeked = position.isFinite && previousPosition.isFinite && abs(position - (previousPosition + elapsed)) > 3
        return elapsed >= interval && (changed || seeked)
    }
}
