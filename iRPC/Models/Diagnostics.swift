import Foundation
import Combine
import UIKit
import Darwin

@MainActor
final class Diagnostics: ObservableObject {
    static let shared = Diagnostics()
    enum Level: Int, CaseIterable, Identifiable {
        case debug, info, warning, error
        var id: Int { rawValue }
        var label: String { ["Debug", "Info", "Warning", "Error"][rawValue] }
    }
    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let level: Level
        let message: String
    }
    @Published var entries: [Entry] = []
    @Published var verbosity: Level = .info
    @Published var lastSuccess: Date?
    @Published var lastFailure: Date?
    @Published var lastFailureDescription = "None recorded"
    @Published var lastPresenceResult: (id: UUID, type: String, diagnosticID: String, success: Bool, message: String)?
    @Published var retryAt: Date?
    @Published var lastLatency: Double?
    @Published var artworkLatency: Double?
    @Published var artworkSource = "Not resolved"
    @Published var requestedActivityType = "Playing"
    @Published var musicKitIssue = "None recorded"
    @Published var authenticationRecovery = "No recovery required"
    @Published var failures = 0
    @Published var retries = 0
    @Published var payload = "No presence request captured"
    var testUntil: Date?
    @Published var sdkStatus = "Awaiting SDK status"
    private var observer: NSObjectProtocol?
    private var lastCaptureSignature = ""
    private var lastCaptureAt = Date.distantPast
    private let cpuStartTime = ProcessInfo.processInfo.systemUptime
    private let cpuStartSeconds = Diagnostics.processCPUSeconds()
    private init() {
        observer = NotificationCenter.default.addObserver(forName: Notification.Name("IRPCSDKEvent"), object: nil, queue: .main) { [weak self] notification in
            let info = notification.userInfo ?? [:]
            Task { @MainActor in self?.consume(info) }
        }
    }
    func log(_ level: Level, _ message: String) {
        guard level.rawValue >= verbosity.rawValue else { return }
        // Only fixed application messages are recorded; SDK error text and credentials are never stored.
        entries.append(Entry(level: level, message: IRPCRedaction.sanitize(message)))
        if entries.count > 500 { entries.removeFirst(entries.count - 500) }
    }
    private func consume(_ info: [AnyHashable: Any]) {
        guard let event = info["event"] as? String else { return }
        switch event {
        case "status":
            sdkStatus = info["status"] as? String ?? "Unknown"
            if sdkStatus == "Ready" { authenticationRecovery = "No recovery required" }
            let error = info["error"] as? Int ?? 0
            let detail = info["detail"] as? Int ?? 0
            log(error == 0 ? .info : .warning, "Discord connection: \(sdkStatus), error \(error), detail \(detail)")
        case "assetSelection":
            let source = info["source"] as? String ?? "Unknown"
            let small = info["small"] as? Bool ?? false
            let description = source + (small ? " · small image configured" : " · no small image")
            if artworkSource != description { artworkSource = description; log(.debug, "Artwork: \(description)") }
        case "activityFallback":
            log(.warning, "Listening is unsupported by this SDK; retrying as Playing")
        case "authRecovery":
            authenticationRecovery = (info["required"] as? Bool ?? false) ? "Reconnect the Discord account" : "Retrying a transient authentication failure"
            log(.warning, authenticationRecovery)
        case "sdkLog":
            let severity = info["severity"] as? String ?? "WARN"
            let message = info["message"] as? String ?? "SDK event"
            log(severity == "ERROR" ? .error : .warning, "Discord SDK: \(message)")
        case "presence":
            let success = info["success"] as? Bool ?? false
            lastLatency = info["latency"] as? Double
            let type = info["activityType"] as? String ?? "Unknown"
            let nativeType = info["nativeType"] as? Int ?? -1
            let categories = ["None", "Network", "HTTP", "Client not ready", "Disabled", "Client destroyed", "Validation", "Aborted", "Authorization", "RPC"]
            let category = categories.indices.contains(nativeType) ? categories[nativeType] : "Unknown"
            let code = info["code"] as? Int ?? 0
            let status = info["status"] as? Int ?? 0
            let description = IRPCRedaction.sanitize(info["description"] as? String ?? "")
            let retryable = info["retryable"] as? Bool ?? false
            let http = status == 0 ? "no HTTP status" : "HTTP \(status)"
            let message = "\(type): \(http), \(category) (type \(nativeType)), code \(code), retryable \(retryable). \(description)"
            retryAt = nil
            lastPresenceResult = (UUID(), type, info["diagnosticID"] as? String ?? "", success, message)
            if success { lastSuccess = Date(); retryAt = nil; authenticationRecovery = "No recovery required"; log(.info, "Presence accepted: \(type)") }
            else { lastFailure = Date(); lastFailureDescription = message; failures += 1; log(.error, "Presence failed: \(message)") }
        case "retry":
            retries += 1
            let delay = info["delay"] as? Double ?? 0
            retryAt = Date().addingTimeInterval(delay)
            log(.warning, "Retry scheduled in \(String(format: "%.1f", delay)) seconds")
        default: break
        }
    }
    func recordArtwork(status: Int?, latency: Double, success: Bool? = nil) {
        artworkLatency = latency
        let succeeded = success ?? (status == 200)
        if succeeded { log(.debug, "Artwork request completed") }
        else { failures += 1; log(.warning, "Artwork request failed (HTTP \(status ?? 0))") }
    }
    func capture(title: String, artist: String, duration: Double, position: Double, hasArtwork: Bool, activityType: String = "Playing", paused: Bool = false, headerSong: Bool = false, timestamps: Bool = true, musicLogo: Bool = true, appleButton: Bool = false, irpcButton: Bool = false, customName: Bool = false, showTitle: Bool = true, showArtist: Bool = true, showAlbum: Bool = false, hasCustomText: Bool = false) {
        let signature = "\(title)|\(artist)|\(activityType)|\(paused)|\(headerSong)|\(timestamps)|\(musicLogo)|\(appleButton)|\(irpcButton)|\(hasArtwork)|\(customName)|\(showTitle)|\(showArtist)|\(showAlbum)|\(hasCustomText)"
        let now = Date()
        guard signature != lastCaptureSignature || now.timeIntervalSince(lastCaptureAt) >= 5 else { return }
        lastCaptureSignature = signature
        lastCaptureAt = now
        let safeDuration = duration.isFinite ? max(0, duration) : 0
        let safePosition = position.isFinite ? max(0, position) : 0
        let name = customName ? "[custom name redacted]" : (headerSong ? "[song title redacted]" : "[artist redacted]")
        let details = hasCustomText ? "[custom text redacted]" : (showTitle ? "[song title redacted]" : "Apple Music")
        let state = [paused ? "Paused" : "", showArtist ? "[artist redacted]" : "", showAlbum ? "[album redacted]" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let object: [String: Any] = ["type": activityType, "name": name, "details": details, "state": state, "duration_seconds": safeDuration, "position_seconds": safePosition, "timestamps_enabled": timestamps && !paused, "large_image": hasArtwork ? "[image reference redacted]" : "none", "small_image": musicLogo ? "[image reference redacted]" : "none", "apple_button": appleButton, "irpc_button": irpcButton]
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { payload = text }
    }
    func sessionChanged() {
        sdkStatus = "Disconnected"
        authenticationRecovery = "Checking the selected application's session"
        lastSuccess = nil
        lastFailure = nil
        lastFailureDescription = "None recorded for this application"
        lastPresenceResult = nil
        retryAt = nil
        payload = "No presence request captured for this application"
        artworkSource = "Not resolved"
        lastCaptureSignature = ""
    }
    func clear() { entries.removeAll(); failures = 0; retries = 0 }
    func logText(filteredBy query: String = "") -> String {
        let formatter = ISO8601DateFormatter()
        return entries.filter { query.isEmpty || $0.message.localizedCaseInsensitiveContains(query) || $0.level.label.localizedCaseInsensitiveContains(query) }
            .map { "\(formatter.string(from: $0.date)) [\($0.level.label)] \($0.message)" }.joined(separator: "\n")
    }
    private static func processCPUSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) +
            Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
    var averageCPU: Double {
        let elapsed = ProcessInfo.processInfo.systemUptime - cpuStartTime
        guard elapsed > 0 else { return 0 }
        return max(0, (Self.processCPUSeconds() - cpuStartSeconds) / elapsed * 100)
    }
    var memoryMB: Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
    func report(authenticated: Bool, ready: Bool, playing: Bool) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        let result = "iRPC diagnostic report\nApp: \(version) (\(build))\niOS: \(UIDevice.current.systemVersion)\nDiscord SDK: bundled 1.0.0, wrapper 425e949\nRequested scopes: SDK default presence scopes; granted scopes unavailable\nAuthenticated: \(authenticated)\nReady: \(ready)\nPlaying: \(playing)\nSDK status: \(sdkStatus)\nLast success: \(lastSuccess?.ISO8601Format() ?? "none")\nLast failure: \(lastFailure?.ISO8601Format() ?? "none") \(lastFailureDescription)\nLast presence duration: \(lastLatency.map { String(format: "%.3f s", $0) } ?? "unavailable")\nScheduled retry: \(retryAt?.ISO8601Format() ?? "none")\nMemory: \(String(format: "%.1f", memoryMB)) MB\nFailures: \(failures), retries: \(retries)\nSanitized activity:\n\(payload)\n\n\(logText())"
        return result
    }
}
