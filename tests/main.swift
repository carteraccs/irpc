import Foundation

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
// Immediate first update; unchanged playback is deduplicated until refresh.
expect(IRPCPresencePolicy.shouldSend(lastSentAt: 0, now: 1, changed: true, previousPosition: 0, position: 0), "first presence")
expect(!IRPCPresencePolicy.shouldSend(lastSentAt: 10, now: 11, changed: true, previousPosition: 0, position: 1), "minimum interval")
expect(!IRPCPresencePolicy.shouldSend(lastSentAt: 10, now: 15, changed: false, previousPosition: 0, position: 5), "deduplicate")
expect(IRPCPresencePolicy.shouldSend(lastSentAt: 10, now: 15, changed: true, previousPosition: 0, position: 5), "track change")
expect(IRPCPresencePolicy.shouldSend(lastSentAt: 10, now: 15, changed: false, previousPosition: 0, position: 20), "seek")
expect(IRPCPresencePolicy.shouldSend(lastSentAt: 10, now: 40, changed: false, previousPosition: 0, position: 30), "refresh")
expect(IRPCPresencePolicy.retryDelay(attempt: 1, retryAfter: 0, jitter: 0) == 2, "initial retry")
expect(IRPCPresencePolicy.retryDelay(attempt: 3, retryAfter: 40, jitter: 0) == 40, "server retry-after")
expect(IRPCPresencePolicy.retryDelay(attempt: 50, retryAfter: 0, jitter: 1) == 257, "bounded exponential with jitter")
expect(IRPCPresencePolicy.retryDelay(attempt: 1, retryAfter: .nan, jitter: 0) == 2, "invalid retry-after")
expect(IRPCPresencePolicy.shouldRetryPresence(retryable: true, running: true, hasPlayback: true), "retry transient error")
expect(!IRPCPresencePolicy.shouldRetryPresence(retryable: false, running: true, hasPlayback: true), "do not retry permanent error")
expect(!IRPCPresencePolicy.shouldRetryPresence(retryable: true, running: true, hasPlayback: false), "do not retry cleared playback")
expect(IRPCPresencePolicy.shouldReconnect(pending: false, authorizing: false, sdkManaged: false, hasToken: true), "reconnect terminal disconnect")
expect(!IRPCPresencePolicy.shouldReconnect(pending: true, authorizing: false, sdkManaged: false, hasToken: true), "coalesce reconnect")
expect(!IRPCPresencePolicy.shouldReconnect(pending: false, authorizing: false, sdkManaged: true, hasToken: true), "respect SDK reconnect and rate limit")
expect(!IRPCPresencePolicy.shouldReconnect(pending: false, authorizing: false, sdkManaged: false, hasToken: false), "no stored session")
expect(IRPCPresencePolicy.activityText("a", minimumBytes: 2).utf8.count == 2, "short title")
expect(IRPCPresencePolicy.activityText(String(repeating: "🎵", count: 100)).utf8.count <= 128, "UTF-8 size limit")
let secret = "Authorization: Bearer abcdefghijklmnopqrstuvwxyz.012345.abcdefghijklmnopqrstuv user@example.com https://example.com/private?token=abc"
let sanitized = IRPCRedaction.sanitize(secret)
expect(!sanitized.contains("abcdefghijklmnopqrstuvwxyz") && !sanitized.contains("user@example.com") && !sanitized.contains("example.com"), "redaction")
let jsonSecret = #"{ "access_token": "secret with spaces", "password": "hidden value" }"#
let jsonSafe = IRPCRedaction.sanitize(jsonSecret)
expect(!jsonSafe.contains("secret with spaces") && !jsonSafe.contains("hidden value"), "quoted secrets")
expect(IRPCRedaction.sanitize("validation error: Activity type must be ActivityTypes::Playing").contains("Activity type must"), "useful native description retained")
let longLog = String(repeating: "safe log entry\n", count: 1000)
expect(IRPCRedaction.sanitize(longLog).count == longLog.count, "log export remains complete")
print("Presence policy tests passed")
