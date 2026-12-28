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
    @Published var lastLatency: Double?
    @Published var artworkLatency: Double?
    @Published var failures = 0
    @Published var retries = 0
    @Published var payload = "No presence request captured"
    var testUntil: Date?
    @Published var sdkStatus = "Awaiting SDK status"
    private var observer: NSObjectProtocol?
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
        entries.append(Entry(level: level, message: message))
        if entries.count > 500 { entries.removeFirst(entries.count - 500) }
    }
    private func consume(_ info: [AnyHashable: Any]) {
        guard let event = info["event"] as? String else { return }
        switch event {
        case "status":
            sdkStatus = info["status"] as? String ?? "Unknown"
            log(.info, "Discord connection: \(sdkStatus)")
        case "presence":
            let success = info["success"] as? Bool ?? false
            lastLatency = info["latency"] as? Double
            if success { lastSuccess = Date(); log(.info, "Presence update accepted") }
            else { failures += 1; log(.warning, "Presence request failed (HTTP \(info["status"] as? Int ?? 0))") }
        case "retry": retries += 1; log(.warning, "Presence retry scheduled")
        default: break
        }
    }
    func recordArtwork(status: Int?, latency: Double) {
        artworkLatency = latency
        if let status = status, status == 200 { log(.debug, "Artwork search completed") }
        else { failures += 1; log(.warning, "Artwork search failed (HTTP \(status ?? 0))") }
    }
    func capture(title: String, artist: String, duration: Double, position: Double, hasArtwork: Bool) {
        let safeDuration = duration.isFinite ? max(0, duration) : 0
        let safePosition = position.isFinite ? max(0, position) : 0
        let object: [String: Any] = ["type": "listening", "name": "Apple Music", "details": "[redacted]", "state": "[redacted]", "duration_seconds": safeDuration, "position_seconds": safePosition, "artwork": hasArtwork ? "[URL redacted]" : "none"]
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { payload = text }
    }
    func clear() { entries.removeAll(); failures = 0; retries = 0 }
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
        let lines = entries.map { "\(ISO8601DateFormatter().string(from: $0.date)) [\($0.level.label)] \($0.message)" }.joined(separator: "\n")
        return "iRPC diagnostic report\nAuthenticated: \(authenticated)\nReady: \(ready)\nPlaying: \(playing)\nSDK status: \(sdkStatus)\nMemory: \(String(format: "%.1f", memoryMB)) MB\nFailures: \(failures), retries: \(retries)\nSanitized presence preview:\n\(payload)\n\n\(lines)"
    }
}
