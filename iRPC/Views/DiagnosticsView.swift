import SwiftUI
import DiscordSocialKit
import NowPlayingKit

struct DiagnosticsView: View {
    @ObservedObject var discord: DiscordManager
    @ObservedObject private var diagnostics = Diagnostics.shared
    @Environment(\.scenePhase) private var scenePhase
    let nowPlaying: NowPlayingData
    let isPlaying: Bool
    let refreshPresence: () -> Void
    @State private var search = ""
    @State private var showTestConfirmation = false

    var body: some View {
        List {
            Section("Connection") {
                LabeledContent("Authenticated", value: discord.isAuthenticated ? "Yes" : "No")
                LabeledContent("Ready", value: discord.isReady ? "Yes" : "No")
                LabeledContent("SDK status", value: diagnostics.sdkStatus)
                LabeledContent("Presence enabled", value: discord.isRunning ? "Yes" : "No")
                LabeledContent("App state", value: scenePhase == .active ? "Active" : (scenePhase == .background ? "Background" : "Inactive"))
                if discord.errorMessage != nil { Text("Discord reported an error. Reconnect or sign in again.").foregroundStyle(.red) }
            }
            Section("Playback") {
                LabeledContent("State", value: isPlaying ? "Playing" : "Stopped")
                LabeledContent("Title", value: nowPlaying.title)
                LabeledContent("Artist", value: nowPlaying.artist)
                if let album = nowPlaying.album { LabeledContent("Album", value: album) }
                LabeledContent("Position", value: "\(Int(max(0, nowPlaying.playbackTime.isFinite ? nowPlaying.playbackTime : 0))) s")
            }
            Section("Presence request preview") {
                Text(diagnostics.payload).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Text("A sanitized representation of the fields passed to the SDK; the SDK uses a native activity object, not JSON. Track text and artwork URLs are redacted.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Performance and requests") {
                LabeledContent("Resident memory", value: String(format: "%.1f MB", diagnostics.memoryMB))
                LabeledContent("CPU average", value: String(format: "%.1f%%", diagnostics.averageCPU))
                LabeledContent("Presence response", value: diagnostics.lastLatency.map { String(format: "%.0f ms", $0 * 1000) } ?? "Unavailable")
                LabeledContent("Artwork response", value: diagnostics.artworkLatency.map { String(format: "%.0f ms", $0 * 1000) } ?? "Unavailable")
                LabeledContent("Last successful update", value: diagnostics.lastSuccess.map { $0.formatted() } ?? "None recorded")
                LabeledContent("Failed requests", value: "\(diagnostics.failures)")
                LabeledContent("Scheduled retries", value: "\(diagnostics.retries)")
                Text("Response timing is measured from SDK submission to callback; network latency is not exposed by the SDK. CPU is the process average since diagnostics started (100% equals one core).").font(.caption).foregroundStyle(.secondary)
            }
            Section("Troubleshooting") {
                Button("Refresh presence", action: refreshPresence).disabled(!discord.isReady || !discord.isRunning || !isPlaying)
                Button("Reconnect") { Diagnostics.shared.log(.info, "Manual reconnect requested"); Task { await discord.setupWithExistingToken() } }.disabled(discord.isAuthorizing)
                Button("Send test presence") { showTestConfirmation = true }.disabled(!discord.isReady || !discord.isRunning)
                Button("Clear artwork cache") { Task { await ArtworkLookup.shared.clear(); diagnostics.log(.info, "Artwork cache cleared") } }
                Button("Clear logs and counters") { diagnostics.clear() }
                ShareLink("Export diagnostic report", item: diagnostics.report(authenticated: discord.isAuthenticated, ready: discord.isReady, playing: isPlaying))
                Text("Track text, artwork URLs, SDK error details, and credentials are excluded from reports.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Logs") {
                Picker("Minimum level", selection: $diagnostics.verbosity) { ForEach(Diagnostics.Level.allCases) { Text($0.label).tag($0) } }
                ForEach(diagnostics.entries.reversed().filter { search.isEmpty || $0.message.localizedCaseInsensitiveContains(search) || $0.level.label.localizedCaseInsensitiveContains(search) }) { entry in
                    VStack(alignment: .leading) {
                        Text("\(entry.date.formatted(date: .omitted, time: .standard)) · \(entry.level.label.uppercased())").font(.caption).foregroundStyle(.secondary)
                        Text(entry.message).font(.caption)
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search logs")
        .navigationTitle("Diagnostics")
        .confirmationDialog("Send a temporary test activity?", isPresented: $showTestConfirmation) {
            Button("Send test") {
                diagnostics.testUntil = Date().addingTimeInterval(10)
                diagnostics.capture(title: "Testing iRPC", artist: "iRPC", duration: 0, position: 0, hasArtwork: false)
                discord.updateCurrentPlayback(id: "irpc-test", title: "Testing iRPC", artist: "iRPC", duration: 0, currentTime: 0, artworkURL: nil)
                diagnostics.log(.info, "Test presence submitted")
                Task {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    diagnostics.testUntil = nil
                    refreshPresence()
                }
            }
        } message: { Text("This temporarily replaces your current activity.") }
    }
}
