import SwiftUI
import DiscordSocialKit

struct DiscordApplicationSettingsView: View {
    @ObservedObject var discord: DiscordManager
    @ObservedObject private var diagnostics = Diagnostics.shared
    @AppStorage(PresencePreferenceKeys.interval) private var updateInterval = 4.0
    @State private var draft: DiscordApplicationConfiguration
    @State private var message = ""
    @State private var testing = false
    let apply: (DiscordApplicationConfiguration) -> Void
    let refreshPresence: () -> Void

    init(discord: DiscordManager, configuration: DiscordApplicationConfiguration,
         apply: @escaping (DiscordApplicationConfiguration) -> Void, refreshPresence: @escaping () -> Void) {
        self.discord = discord
        self._draft = State(initialValue: configuration)
        self.apply = apply
        self.refreshPresence = refreshPresence
    }

    var body: some View {
        Form {
            Section("Discord Application") {
                Toggle("Use custom application", isOn: $draft.useCustom)
                if draft.useCustom {
                    TextField("Application ID", text: $draft.applicationID)
                        .keyboardType(.numberPad).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Application name (optional)", text: $draft.applicationName)
                    Text("This SDK may display the application's registered Discord name instead.").font(.caption).foregroundStyle(.secondary)
                    Text("Create a public client in the Discord Developer Portal. No client secret is needed. Changing applications requires that application's own authorization.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Application", value: "iRPC default")
                }
                Link("Open Discord Developer Portal", destination: URL(string: "https://discord.com/developers/applications")!)
            }
            Section("Images") {
                if draft.useCustom {
                    TextField("Large image key or HTTPS URL", text: $draft.largeImage).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Small image key or HTTPS URL", text: $draft.smallImage).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                TextField("Fallback image key or HTTPS URL", text: $draft.fallbackImage).textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Leave images blank for automatic artwork or text-only presence. Asset keys must exist in the active Discord application's Rich Presence assets.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Connection") {
                LabeledContent("Status", value: discord.isReady ? "Ready" : (discord.isAuthorizing ? "Authorizing" : "Not ready"))
                Button("Test Connection") { testConnection() }.disabled(testing || discord.isAuthorizing)
                Button("Test Rich Presence") { Task { await testPresence() } }.disabled(testing || !discord.isReady)
                if let error = discord.errorMessage { Text(IRPCRedaction.sanitize(error)).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            Section {
                Button("Save Configuration") { save(draft) }.disabled(testing || discord.isAuthorizing)
                Button("Reset to Defaults", role: .destructive) { save(DiscordApplicationConfiguration()) }.disabled(testing || discord.isAuthorizing)
            }
        }
        .navigationTitle("Discord Application")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: discord.isReady) { _, ready in
            if ready { message = "Discord is ready for the active application." }
        }
    }

    private func save(_ value: DiscordApplicationConfiguration) {
        if let error = value.validationError { message = error; return }
        do {
            try value.save()
            draft = value
            apply(value)
            message = "Configuration saved. Connect Discord if this application has not been authorized."
        } catch { message = "Could not save configuration." }
    }

    private func testConnection() {
        guard draft == DiscordApplicationConfiguration.load() else { message = "Save the configuration before testing."; return }
        guard !discord.isReady else { message = "Discord is already connected and ready."; return }
        message = "Connecting using the active application's session…"
        if discord.hasStoredToken() { Task { await discord.setupWithExistingToken() } }
        else { discord.authorize(); message = "Complete Discord authorization for this application." }
    }

    @MainActor private func testPresence() async {
        guard draft == DiscordApplicationConfiguration.load() else { message = "Save the configuration before testing."; return }
        guard discord.isReady, discord.isAuthenticated else { message = "Connect Discord first."; return }
        testing = true
        var prior = diagnostics.lastPresenceResult?.id
        let testID = "irpc-diagnostic-Playing-\(UUID().uuidString)"
        let wasRunning = discord.isRunning
        let timeout = max(20, min(60, updateInterval.isFinite ? updateInterval : 4) * 3 + 15)
        diagnostics.testUntil = Date().addingTimeInterval(timeout)
        discord.setDiagnosticListening(false)
        discord.setDiagnosticImagesEnabled(true)
        discord.setImageConfiguration(large: draft.useCustom ? draft.largeImage : "", small: draft.useCustom ? draft.smallImage : "", fallback: draft.fallbackImage)
        if !wasRunning { discord.startPresenceUpdates() }
        discord.updateCurrentPlayback(id: testID, title: "Testing iRPC", artist: "iRPC", duration: 0, currentTime: 0, artworkURL: nil)
        defer {
            diagnostics.testUntil = nil
            if wasRunning { refreshPresence() } else { discord.stopPresenceUpdates() }
            testing = false
        }
        for _ in 0..<Int(timeout * 4) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let result = diagnostics.lastPresenceResult, result.id != prior, result.diagnosticID == testID {
                prior = result.id
                if result.success { message = "Discord accepted the test request. Check the activity from another account."; return }
                let error = result.message.lowercased()
                if error.contains("validation") && (error.contains("image") || error.contains("asset")) {
                    message = "An image was rejected; waiting for the automatic fallback…"
                    continue
                }
                message = "Test failed: \(result.message)"
                return
            }
        }
        message = "No Discord callback arrived within \(Int(timeout)) seconds. Check Diagnostics for connection details."
    }
}
