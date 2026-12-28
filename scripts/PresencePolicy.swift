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
                           previousPosition: Double, position: Double) -> Bool {
        guard lastSentAt > 0 else { return true }
        let elapsed = max(0, now - lastSentAt)
        let seeked = position.isFinite && previousPosition.isFinite && abs(position - (previousPosition + elapsed)) > 3
        return elapsed >= 4 && (changed || seeked || elapsed >= 30)
    }
}
