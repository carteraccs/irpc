import SwiftUI
import DiscordSocialKit
import NowPlayingKit
import MusicKit
import UniformTypeIdentifiers
import UIKit

private struct DiagnosticShareSheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct DiagnosticTextFile: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct DiagnosticsView: View {
    @ObservedObject var discord: DiscordManager
    @ObservedObject private var diagnostics = Diagnostics.shared
    @AppStorage(PresencePreferenceKeys.interval) private var updateInterval = 4.0
    @StateObject private var asset = AssetInspector()
    @Environment(\.scenePhase) private var scenePhase
    let nowPlaying: NowPlayingData
    let isPlaying: Bool
    let applicationConfiguration: DiscordApplicationConfiguration
    let refreshPresence: () -> Void
    @State private var search = ""
    @State private var copied = false
    @State private var confirmClear = false
    @State private var exporting = false
    @State private var sharing = false
    @State private var sharedText = ""
    @State private var document = DiagnosticTextFile(text: "")
    @State private var running = false
    @State private var testResults: [String] = []

    private var report: String {
        diagnostics.report(authenticated: discord.isAuthenticated, ready: discord.isReady, playing: isPlaying)
            + "\nApplication: \(applicationConfiguration.useCustom ? "custom" : "default")"
            + "\nRequested activity: \(diagnostics.requestedActivityType)"
            + "\nMusicKit authorization: \(String(describing: MusicAuthorization.currentStatus))"
            + "\nMusicKit issue: \(diagnostics.musicKitIssue)"
            + "\nAuthentication recovery: \(diagnostics.authenticationRecovery)"
            + "\nDiscord error: \(IRPCRedaction.sanitize(discord.errorMessage ?? "none"))"
            + "\nApp state: \(scenePhase == .active ? "active" : (scenePhase == .background ? "background" : "inactive"))"
            + "\n\nDiagnostic tests:\n" + testResults.joined(separator: "\n")
            + "\nArtwork: \(asset.status), \(asset.response), \(asset.dimensions), \(asset.cache), \(asset.failure)"
    }
    private func copy(_ text: String) {
        Task {
            let safe = await Task.detached(priority: .utility) { IRPCRedaction.sanitize(text) }.value
            UIPasteboard.general.string = safe
            copied = true
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            copied = false
        }
    }
    private var filteredEntries: [Diagnostics.Entry] {
        diagnostics.entries.reversed().filter { search.isEmpty || $0.message.localizedCaseInsensitiveContains(search) || $0.level.label.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            Section("Connection") {
                LabeledContent("Authenticated", value: discord.isAuthenticated ? "Yes" : "No")
                LabeledContent("Ready", value: discord.isReady ? "Yes" : "No")
                LabeledContent("SDK status", value: diagnostics.sdkStatus)
                LabeledContent("Application", value: applicationConfiguration.useCustom ? "Custom" : "iRPC default")
                LabeledContent("Application ID", value: String(applicationConfiguration.activeApplicationID))
                LabeledContent("Authentication recovery", value: diagnostics.authenticationRecovery)
                if let error = discord.errorMessage { Text(IRPCRedaction.sanitize(error)).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                LabeledContent("MusicKit authorization", value: String(describing: MusicAuthorization.currentStatus))
                LabeledContent("Requested scopes", value: "SDK default presence scopes")
                LabeledContent("Presence enabled", value: discord.isRunning ? "Yes" : "No")
                LabeledContent("Requested activity", value: diagnostics.requestedActivityType)
                LabeledContent("App state", value: scenePhase == .active ? "Active" : (scenePhase == .background ? "Background" : "Inactive"))
                LabeledContent("App", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                LabeledContent("iOS", value: UIDevice.current.systemVersion)
                LabeledContent("Discord SDK", value: "1.0.0 · wrapper 425e949")
            }
            Section("Playback") {
                LabeledContent("State", value: isPlaying ? "Playing" : "Stopped")
                LabeledContent("Title", value: nowPlaying.title)
                LabeledContent("Artist", value: nowPlaying.artist)
                if let album = nowPlaying.album { LabeledContent("Album", value: album) }
            }
            Section("Presence request preview") {
                Text(diagnostics.payload).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Text("Sanitized SDK fields, not wire JSON. Track text and image URL are redacted.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Requests and performance") {
                LabeledContent("Resident memory", value: String(format: "%.1f MB", diagnostics.memoryMB))
                LabeledContent("CPU average", value: String(format: "%.1f%%", diagnostics.averageCPU))
                LabeledContent("Presence response", value: diagnostics.lastLatency.map { String(format: "%.0f ms", $0 * 1000) } ?? "Unavailable")
                LabeledContent("Artwork response", value: diagnostics.artworkLatency.map { String(format: "%.0f ms", $0 * 1000) } ?? "Unavailable")
                LabeledContent("Last success", value: diagnostics.lastSuccess.map { $0.formatted() } ?? "None")
                LabeledContent("Last failure", value: diagnostics.lastFailure.map { $0.formatted() } ?? "None")
                Text(diagnostics.lastFailureDescription).font(.caption).textSelection(.enabled)
                LabeledContent("Failures / retries", value: "\(diagnostics.failures) / \(diagnostics.retries)")
                LabeledContent("Scheduled retry", value: diagnostics.retryAt.map { $0.formatted() } ?? "None recorded")
            }
            Section("Artwork inspector") {
                LabeledContent("Presence artwork", value: diagnostics.artworkSource)
                LabeledContent("MusicKit issue", value: diagnostics.musicKitIssue)
                LabeledContent("Source", value: asset.source)
                LabeledContent("URL", value: asset.displayURL).textSelection(.enabled)
                LabeledContent("Status", value: asset.status)
                LabeledContent("Response", value: asset.response)
                LabeledContent("Cache", value: asset.cache)
                LabeledContent("Dimensions", value: asset.dimensions)
                LabeledContent("Failure", value: asset.failure)
                Button("Inspect album artwork") { Task { _ = await asset.inspect(nowPlaying.artworkURL) } }
                Button("Inspect artist artwork") { Task { let url = await ArtworkLookup.shared.artistURL(name: nowPlaying.artist); _ = await asset.inspect(url) } }
                Text("An HTTP image check cannot confirm Discord's image proxy rendered it. Application asset identifiers depend on Discord portal configuration.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Diagnostic tests") {
                Button("Run all diagnostics") { Task { await runAll() } }.disabled(running)
                ForEach(["Authentication", "Connection", "SDK readiness", "Playback", "Network", "Album artwork", "Artist artwork", "Playing activity", "Listening activity", "Presence submission", "Discord asset resolution"], id: \.self) { name in
                    Button("Test \(name)") { Task { await run([name]) } }.disabled(running)
                }
                ForEach(Array(testResults.enumerated()), id: \.offset) { _, result in
                    Text(result).font(.caption).textSelection(.enabled)
                }
            }
            Section("Troubleshooting") {
                Button("Refresh presence", action: refreshPresence).disabled(!discord.isReady || !discord.isRunning || !isPlaying)
                Button("Reconnect") { diagnostics.log(.info, "Manual reconnect requested"); Task { await discord.setupWithExistingToken() } }.disabled(discord.isAuthorizing || discord.isReady)
                Button("Clear artwork cache") { Task { await ArtworkLookup.shared.clear(); URLCache.shared.removeAllCachedResponses(); NotificationCenter.default.post(name: Notification.Name("IRPCArtworkCacheCleared"), object: nil); diagnostics.log(.info, "Artwork cache cleared") } }
                Button("Copy complete diagnostic report") { copy(report) }
                Button("Share logs and report") {
                    let snapshot = report
                    Task { sharedText = await Task.detached(priority: .utility) { IRPCRedaction.sanitize(snapshot) }.value; sharing = true }
                }
                Button("Export logs as TXT") {
                    let snapshot = report
                    Task { document = DiagnosticTextFile(text: await Task.detached(priority: .utility) { IRPCRedaction.sanitize(snapshot) }.value); exporting = true }
                }
                Button("Clear logs", role: .destructive) { confirmClear = true }
            }
            Section("Logs") {
                Picker("Minimum level", selection: $diagnostics.verbosity) { ForEach(Diagnostics.Level.allCases) { Text($0.label).tag($0) } }
                Button("Copy all logs") { copy(diagnostics.logText()) }
                Button("Copy filtered logs") { copy(diagnostics.logText(filteredBy: search)) }
                ForEach(filteredEntries) { entry in
                    VStack(alignment: .leading) {
                        Text("\(entry.date.ISO8601Format()) · \(entry.level.label.uppercased())").font(.caption).foregroundStyle(.secondary)
                        Text(entry.message).font(.caption)
                    }
                    .contextMenu { Button("Copy entry") { copy("\(entry.date.ISO8601Format()) [\(entry.level.label)] \(entry.message)") } }
                }
            }
        }
        .onAppear { asset.prepare(nowPlaying.artworkURL) }
        .onChange(of: nowPlaying.artworkURL) { _, url in asset.prepare(url) }
        .searchable(text: $search, prompt: "Search logs")
        .navigationTitle("Diagnostics")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(copied ? "Copied" : "Copy Logs") { copy(diagnostics.logText()) } } }
        .confirmationDialog("Clear all logs and counters?", isPresented: $confirmClear) { Button("Clear", role: .destructive) { diagnostics.clear() } }
        .sheet(isPresented: $sharing) { DiagnosticShareSheet(text: sharedText) }
        .fileExporter(isPresented: $exporting, document: document, contentType: .plainText, defaultFilename: "iRPC-diagnostics") { result in
            if case .failure = result { diagnostics.log(.error, "Diagnostic file export failed") }
        }
    }

    private func runAll() async {
        await run(["Authentication", "Connection", "SDK readiness", "Playback", "Network", "Album artwork", "Artist artwork", "Playing activity", "Listening activity", "Presence submission", "Discord asset resolution"])
    }
    @MainActor private func run(_ names: [String]) async {
        guard !running else { return }
        running = true
        defer { running = false }
        for name in names {
            let start = ProcessInfo.processInfo.systemUptime
            let result = await perform(name)
            let message = "\(name): \(result) (\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - start)) s)"
            testResults.append(IRPCRedaction.sanitize(message))
            if testResults.count > 50 { testResults.removeFirst() }
            diagnostics.log(.info, "Test \(message)")
        }
    }
    @MainActor private func perform(_ name: String) async -> String {
        switch name {
        case "Authentication": return discord.isAuthenticated ? "Authenticated; granted scopes are not exposed by the wrapper" : "Not authenticated"
        case "Connection": return discord.isAuthenticated ? "Connected according to SDK" : "Not connected"
        case "SDK readiness": return discord.isReady ? "Ready" : "Not ready"
        case "Playback": return isPlaying && !nowPlaying.title.isEmpty ? "Playback detected" : "No active playback detected"
        case "Network":
            do {
                var request = URLRequest(url: URL(string: "https://itunes.apple.com/search?term=music&limit=1")!)
                request.timeoutInterval = 10
                let (_, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                return (200...299).contains(code) ? "Apple catalog reachable (HTTP \(code))" : "Apple catalog returned HTTP \(code)"
            } catch { return "Failed: \(IRPCRedaction.sanitize(error.localizedDescription))" }
        case "Album artwork": return await asset.inspect(nowPlaying.artworkURL) ? "Image decoded: \(asset.dimensions), \(asset.response)" : "Failed: \(asset.failure)"
        case "Artist artwork":
            let url = await ArtworkLookup.shared.artistURL(name: nowPlaying.artist)
            return await asset.inspect(url) ? "Image decoded: \(asset.dimensions), \(asset.response)" : "Unavailable: \(asset.failure)"
        case "Playing activity", "Listening activity", "Presence submission", "Discord asset resolution":
            guard discord.isAuthenticated && discord.isReady else { return "Unavailable: Discord is not ready" }
            if name == "Discord asset resolution" {
                guard let url = nowPlaying.artworkURL, url.scheme?.lowercased() == "https", url.absoluteString.utf8.count <= 256 else {
                    return "Unavailable: no Discord-compatible HTTPS artwork URL"
                }
                guard await asset.inspect(url) else { return "Artwork fetch failed: \(asset.failure)" }
            }
            let listening = name == "Listening activity"
            let expected = listening ? "Listening" : "Playing"
            var oldID = diagnostics.lastPresenceResult?.id
            let diagnosticID = "irpc-diagnostic-\(expected)-\(UUID().uuidString)"
            let wasRunning = discord.isRunning
            let timeout = max(20, min(60, updateInterval.isFinite ? updateInterval : 4) * 3 + 15)
            diagnostics.testUntil = Date().addingTimeInterval(timeout)
            discord.setDiagnosticListening(listening)
            discord.setDiagnosticImagesEnabled(name == "Discord asset resolution")
            diagnostics.capture(title: "Testing iRPC", artist: "iRPC", duration: 0, position: 0, hasArtwork: name == "Discord asset resolution", activityType: expected, musicLogo: name == "Discord asset resolution")
            if !wasRunning { discord.startPresenceUpdates() }
            discord.updateCurrentPlayback(id: diagnosticID, title: "Testing iRPC", artist: "iRPC", duration: 0, currentTime: 0, artworkURL: name == "Discord asset resolution" ? nowPlaying.artworkURL : nil)
            defer {
                diagnostics.testUntil = nil
                discord.setDiagnosticListening(false)
                discord.setDiagnosticImagesEnabled(true)
                if wasRunning { refreshPresence() } else { discord.stopPresenceUpdates() }
            }
            for _ in 0..<Int(timeout * 4) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let outcome = diagnostics.lastPresenceResult, outcome.id != oldID, outcome.type == expected, outcome.diagnosticID == diagnosticID {
                    oldID = outcome.id
                    if outcome.success { return "SDK accepted \(expected); Discord rendering and image proxy are not confirmed" }
                    let error = outcome.message.lowercased()
                    if error.contains("validation") && (error.contains("image") || error.contains("asset")) { continue }
                    return "SDK rejected: \(outcome.message)"
                }
            }
            return "No matching SDK callback within \(Int(timeout)) seconds"
        default: return "Unknown test"
        }
    }
}
