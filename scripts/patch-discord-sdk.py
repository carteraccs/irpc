#!/usr/bin/env python3
"""Apply a small, deterministic patch to the pinned DiscordSocialKit checkout."""
from pathlib import Path
import sys
import stat
import hashlib

path = Path(sys.argv[1])
source = path.read_text()
policy_path = Path(__file__).parent / "PresencePolicy.swift"
redaction_path = Path(__file__).parent.parent / "iRPC/Models/DiagnosticRedaction.swift"
patch_hash = hashlib.sha256(Path(__file__).read_bytes() + policy_path.read_bytes() + redaction_path.read_bytes()).hexdigest()
marker = "// IRPC_PATCH_VERSION: "
if source.startswith(marker):
    if source.splitlines()[0] == marker + patch_hash:
        raise SystemExit(0)
    raise SystemExit("SDK checkout contains a different iRPC patch; resolve a clean checkout")

def replace(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit(f"Unexpected DiscordSocialKit source: {old[:90]!r}")
    source = source.replace(old, new, 1)

def find_required(needle, start=0):
    try:
        return source.index(needle, start)
    except ValueError:
        raise SystemExit(f"SDK patch failed: required source block missing: {needle[:90]!r}")

replace("private let presenceUpdateInterval: TimeInterval = 15", """private let presenceUpdateInterval: TimeInterval = 15
	private var lastSentAt: TimeInterval = 0
	private let minimumSendInterval: TimeInterval = 4
	private let refreshInterval: TimeInterval = 30""")

start = find_required("\t\t// Check cache first")
end = find_required("\n\t\t// Add assets to activity", start)
source = source[:start] + """		// Use the artwork already resolved by the application; never wait on a catalog request.
		if let url = artworkURL, validateAssetURL(url) {
			var artworkStr = makeDiscordString(from: url.absoluteString)
			var hoverText = makeDiscordString(from: "\\(title) by \\(artist)")
			Discord_ActivityAssets_SetLargeImage(&assets, &artworkStr)
			Discord_ActivityAssets_SetLargeText(&assets, &hoverText)
		}
""" + source[end:]
replace("nameStr.size = Int(Int32(4))", 'nameStr.size = "Apple Music".utf8.count')

replace("currentPlaybackInfo = (id, title, artist, duration, currentTime, artworkURL)", """currentPlaybackInfo = (id, title, artist, duration, currentTime, artworkURL)
		publishIfNeeded()""")

replace("\tpublic func clearPlayback() {\n\t\tcurrentPlaybackInfo = nil", """	private func publishIfNeeded() {
		guard isRunning, isAuthenticated, isReady,
			let info = currentPlaybackInfo, !info.title.isEmpty, !info.artist.isEmpty else { return }
		let now = ProcessInfo.processInfo.systemUptime
		let elapsed = now - lastSentAt
		let changed = info.id != lastId || info.title != lastTitle ||
			info.artist != lastArtist || info.artworkURL != lastArtwork ||
			info.duration != lastDuration
		let seeked = lastSentAt > 0 && abs(info.currentTime - (lastCurrentTime + elapsed)) > 3
		guard lastSentAt == 0 || (elapsed >= minimumSendInterval &&
			(changed || seeked || elapsed >= refreshInterval)) else { return }

		lastId = info.id
		lastTitle = info.title
		lastArtist = info.artist
		lastArtwork = info.artworkURL
		lastDuration = info.duration
		lastCurrentTime = info.currentTime
		lastSentAt = now
		Task { @MainActor in
			guard self.isRunning, self.isAuthenticated, self.isReady,
				let current = self.currentPlaybackInfo,
				current.id == info.id, current.title == info.title,
				current.artist == info.artist, current.artworkURL == info.artworkURL else {
				self.lastTitle = ""
				return
			}
			await self.updateRichPresence(id: current.id, title: current.title, artist: current.artist,
				duration: current.duration, currentTime: current.currentTime, artworkURL: current.artworkURL)
		}
	}

	public func clearPlayback() {
		guard currentPlaybackInfo != nil || !lastTitle.isEmpty else { return }
		lastTitle = ""
		lastSentAt = 0
		currentPlaybackInfo = nil""")

replace("await stopUpdates()  // Clear any existing timer first", """updateTimer?.invalidate()
		updateTimer = nil
		lastSentAt = 0
		guard isRunning else { return }""")
start = find_required("\t\t// Perform an immediate update if we have playback info")
end = find_required("\n\tprivate func handleError", start)
source = source[:start] + """		publishIfNeeded()
		// A periodic fallback; normal track changes are handled by updateCurrentPlayback.
		updateTimer = Timer.scheduledTimer(withTimeInterval: presenceUpdateInterval, repeats: true) { [weak self] _ in
			Task { @MainActor in
				self?.publishIfNeeded()
			}
		}
	}
""" + source[end:]

# The native SDK reports request completion and retry-after; never log raw SDK
# errors or response bodies because they can contain credentials.
replace("Discord_Activity_SetType(&activity, Discord_ActivityTypes_Playing)",
        "Discord_Activity_SetType(&activity, Discord_ActivityTypes_Listening)")
replace("\tprivate let refreshInterval: TimeInterval = 30", """\tprivate let refreshInterval: TimeInterval = 30
\tprivate var inFlight = false
\tprivate var retryAttempt = 0
\tprivate var retryNotBefore: TimeInterval = 0
\tprivate var presenceGeneration = 0
\tprivate var retryWork: DispatchWorkItem?""")
replace("\t\tlet manager: DiscordManager\n\t}", """\t\tlet manager: DiscordManager
\t\tlet sentAt: TimeInterval
\t\tlet generation: Int
\t\tlet artworkPtr: UnsafeMutablePointer<UInt8>?
\t\tlet hoverPtr: UnsafeMutablePointer<UInt8>?
\t}""")
start = find_required("\t\t\t\tif let result = result {", find_required("private static let richPresenceCallback"))
end = find_required("\n\t\t\t}", start)
source = source[:start] + """\t\t\t\tlet success = result.map { Discord_ClientResult_Successful($0) } ?? false
\t\t\t\tlet retryable = result.map { Discord_ClientResult_Retryable($0) } ?? true
\t\t\t\tlet retryAfter = result.map { Double(Discord_ClientResult_RetryAfter($0)) } ?? 0
\t\t\t\tlet status = result.map { Int(Discord_ClientResult_Status($0).rawValue) } ?? 0
\t\t\t\tlet latency = ProcessInfo.processInfo.systemUptime - context.sentAt
\t\t\t\tlet manager = context.manager
\t\t\t\tlet generation = context.generation
\t\t\t\tTask { @MainActor in
\t\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\t\tuserInfo: [\"event\": \"presence\", \"success\": success, \"status\": status, \"latency\": latency])
\t\t\t\t\tmanager.presenceCompleted(success: success, retryable: retryable || status == 429,
\t\t\t\t\t\tretryAfter: retryAfter, generation: generation)
\t\t\t\t}""" + source[end:]
replace("\t\t\t\t\tcontext.statePtr.deallocate()\n\t\t\t\t\tcontextPtr.deallocate()", """\t\t\t\t\tcontext.statePtr.deallocate()
\t\t\t\t\tcontext.artworkPtr?.deallocate()
\t\t\t\t\tcontext.hoverPtr?.deallocate()
\t\t\t\t\tcontextPtr.deinitialize(count: 1)
\t\t\t\t\tcontextPtr.deallocate()""")
replace("\t\t// Use the artwork already resolved by the application; never wait on a catalog request.\n\t\tif let url", "\t\tvar artworkPtr: UnsafeMutablePointer<UInt8>?\n\t\tvar hoverPtr: UnsafeMutablePointer<UInt8>?\n\t\t// Use resolved artwork without waiting on the catalog.\n\t\tif let url")
replace("\t\t\tvar hoverText = makeDiscordString(from: \"\\(title) by \\(artist)\")", "\t\t\tvar hoverText = makeDiscordString(from: \"\\(title) by \\(artist)\")\n\t\t\tartworkPtr = artworkStr.ptr\n\t\t\thoverPtr = hoverText.ptr")
replace("\t\t\tmanager: self\n\t\t)", """\t\t\tmanager: self,
\t\t\tsentAt: ProcessInfo.processInfo.systemUptime,
\t\t\tgeneration: presenceGeneration,
\t\t\tartworkPtr: artworkPtr,
\t\t\thoverPtr: hoverPtr
\t\t)""")
replace("\t\tguard isRunning, isAuthenticated, isReady,\n\t\t\tlet info", "\t\tguard isRunning, isAuthenticated, isReady, !inFlight,\n\t\t\tProcessInfo.processInfo.systemUptime >= retryNotBefore,\n\t\t\tlet info")
replace("\t\tlastSentAt = now\n\t\tTask { @MainActor in", "\t\tlastSentAt = now\n\t\tinFlight = true\n\t\tTask { @MainActor in")
replace("\t\t\t\tself.lastTitle = \"\"\n\t\t\t\treturn", "\t\t\t\tself.inFlight = false\n\t\t\t\tself.lastTitle = \"\"\n\t\t\t\treturn")
replace("\tpublic func clearPlayback() {\n\t\tguard", """\tprivate func presenceCompleted(success: Bool, retryable: Bool, retryAfter: TimeInterval, generation: Int) {
\t\tinFlight = false
\t\tguard generation == presenceGeneration else { publishIfNeeded(); return }
\t\tif success {
\t\t\tretryAttempt = 0
\t\t\tretryNotBefore = 0
\t\t} else if retryable && isRunning && currentPlaybackInfo != nil {
\t\t\tretryAttempt += 1
\t\t\tlet exponential = min(300.0, pow(2.0, Double(min(retryAttempt, 8))))
\t\t\tlet serverDelay = retryAfter.isFinite ? max(0, retryAfter) : 0
\t\t\tlet delay = max(serverDelay, exponential) + Double.random(in: 0...1)
\t\t\tretryNotBefore = ProcessInfo.processInfo.systemUptime + delay
\t\t\tlastTitle = \"\"
\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil, userInfo: [\"event\": \"retry\"])
\t\t\tretryWork?.cancel()
\t\t\tlet work = DispatchWorkItem { [weak self] in self?.publishIfNeeded() }
\t\t\tretryWork = work
\t\t\tDispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
\t\t}
\t}

\tpublic func clearPlayback() {
\t\tpresenceGeneration += 1
\t\tretryWork?.cancel()
\t\tretryNotBefore = 0
\t\tretryAttempt = 0
\t\tguard""")
replace("\t\t\tif error != Discord_Client_Error_None {", """\t\t\tlet statusName: String
\t\t\tswitch status {
\t\t\tcase Discord_Client_Status_Ready: statusName = \"Ready\"
\t\t\tcase Discord_Client_Status_Connected: statusName = \"Connected\"
\t\t\tcase Discord_Client_Status_Connecting: statusName = \"Connecting\"
\t\t\tcase Discord_Client_Status_Reconnecting: statusName = \"Reconnecting\"
\t\t\tcase Discord_Client_Status_HttpWait: statusName = \"Rate limit wait\"
\t\t\tcase Discord_Client_Status_Disconnected: statusName = \"Disconnected\"
\t\t\tdefault: statusName = \"Other\"
\t\t\t}
\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil, userInfo: [\"event\": \"status\", \"status\": statusName])
\t\t\tif error != Discord_Client_Error_None {""")

# The SDK performs its own reconnecting/HTTP-wait states. Only retry after it
# reaches a terminal disconnect; avoid overlapping attempts and honor backoff.
replace("\tprivate var retryWork: DispatchWorkItem?", """\tprivate var retryWork: DispatchWorkItem?
\tprivate var reconnectWork: DispatchWorkItem?
\tprivate var reconnectAttempt = 0""")
replace("\t\t\t\tmanager.isReady = true", """\t\t\t\tmanager.reconnectWork?.cancel()
\t\t\t\tmanager.reconnectWork = nil
\t\t\t\tmanager.reconnectAttempt = 0
\t\t\t\tmanager.isReady = true""")
replace("\t\t\t\tmanager.isReady = false\n\t\t\tdefault:", "\t\t\t\tmanager.isReady = false\n\t\t\t\tmanager.scheduleReconnect()\n\t\t\tdefault:")
replace("\t\t\t\tmanager.handleError(\"Connection error \\(error): \\(errorDetail)\")\n\t\t\t\treturn", "\t\t\t\tmanager.handleError(\"Discord connection error\")\n\t\t\t\tDispatchQueue.main.async { manager.scheduleReconnect() }\n\t\t\t\treturn")
replace("\tprivate func handleError(_ message: String) {", """\tprivate func scheduleReconnect() {
\t\tguard reconnectWork == nil, !isAuthorizing, loadExistingToken() != nil else { return }
\t\treconnectAttempt += 1
\t\tlet delay = min(300.0, pow(2.0, Double(min(reconnectAttempt, 8)))) + Double.random(in: 0...1)
\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil, userInfo: [\"event\": \"retry\"])
\t\tlet work = DispatchWorkItem { [weak self] in
\t\t\tguard let self = self else { return }
\t\t\tself.reconnectWork = nil
\t\t\tguard !self.isReady && !self.isAuthorizing else { return }
\t\t\tTask { @MainActor in
\t\t\t\tawait self.setupWithExistingToken()
\t\t\t\t// A callback may never arrive after a network interruption.
\t\t\t\tlet timeout = DispatchWorkItem { [weak self] in
\t\t\t\t\tguard let self = self else { return }
\t\t\t\t\tself.reconnectWork = nil
\t\t\t\t\tif !self.isReady { self.scheduleReconnect() }
\t\t\t\t}
\t\t\t\tif !self.isReady && self.reconnectWork == nil {
\t\t\t\t\tself.reconnectWork = timeout
\t\t\t\t\tDispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
\t\t\t\t}
\t\t\t}
\t\t}
\t\treconnectWork = work
\t\tDispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
\t}

\tprivate func handleError(_ message: String) {""")


replace("\tprivate var reconnectAttempt = 0", "\tprivate var reconnectAttempt = 0\n\tprivate var sdkReconnectInProgress = false")
replace("\t\t\tlet statusName: String\n", """\t\t\tmanager.sdkReconnectInProgress = status == Discord_Client_Status_Connecting ||
\t\t\t\tstatus == Discord_Client_Status_Reconnecting || status == Discord_Client_Status_HttpWait ||
\t\t\t\tstatus == Discord_Client_Status_Connected
\t\t\tlet statusName: String
""")
replace("\t\t\t\tDispatchQueue.main.async { manager.scheduleReconnect() }", "\t\t\t\tif status == Discord_Client_Status_Disconnected { DispatchQueue.main.async { manager.scheduleReconnect() } }")
replace("\t\tguard reconnectWork == nil, !isAuthorizing, loadExistingToken() != nil else { return }", "\t\tguard reconnectWork == nil, !isAuthorizing, !sdkReconnectInProgress, loadExistingToken() != nil else { return }")
replace("\t\t\tguard !self.isReady && !self.isAuthorizing else { return }", "\t\t\tguard !self.isReady && !self.isAuthorizing && !self.sdkReconnectInProgress else { return }")
replace('print("[Discord \\(severityStr)] \\(messageStr)")', 'print("[Discord \\(severityStr)] SDK event (details suppressed)")')
replace('print("❌ Connection Error: \\(error) - Details: \\(errorDetail)")', 'print("❌ Discord connection error")')

replace("Thread.sleep(forTimeInterval: 0.01)", "Thread.sleep(forTimeInterval: 0.05)")


# SDK activity wrappers own native allocations. Release them after submission;
# the caller-owned string buffers remain alive through the completion callback.
replace("\t\tDiscord_Activity_Init(&activity)\n\n\t\t// Set activity type first", "\t\tDiscord_Activity_Init(&activity)\n\t\tdefer { Discord_Activity_Drop(&activity) }\n\n\t\t// Set activity type first")
replace("\t\tDiscord_ActivityAssets_Init(&assets)", "\t\tDiscord_ActivityAssets_Init(&assets)\n\t\tdefer { Discord_ActivityAssets_Drop(&assets) }")
replace("\t\tDiscord_ActivityTimestamps_Init(&timestamps)", "\t\tDiscord_ActivityTimestamps_Init(&timestamps)\n\t\tdefer { Discord_ActivityTimestamps_Drop(&timestamps) }")


# A disconnected SDK request may never invoke its callback. Invalidate its
# generation, and ensure the first Ready event republishes current playback.
replace("\t\t\t\tmanager.isReady = true\n\t\t\t\tif manager.username", "\t\t\t\tmanager.isReady = true\n\t\t\t\tmanager.publishIfNeeded()\n\t\t\t\tif manager.username")
replace("\t\t\t\tmanager.isAuthenticated = false\n\t\t\t\tmanager.isReady = false\n\t\t\t\tmanager.scheduleReconnect()", "\t\t\t\tmanager.isAuthenticated = false\n\t\t\t\tmanager.isReady = false\n\t\t\t\tmanager.invalidatePresenceConnection()\n\t\t\t\tmanager.scheduleReconnect()")
replace("\t\t\t\tmanager.handleError(\"Discord connection error\")", "\t\t\t\tmanager.invalidatePresenceConnection()\n\t\t\t\tmanager.handleError(\"Discord connection error\")")
replace("\tprivate func presenceCompleted(success: Bool, retryable: Bool, retryAfter: TimeInterval, generation: Int) {\n\t\tinFlight = false\n\t\tguard generation == presenceGeneration else { publishIfNeeded(); return }", """\tprivate func invalidatePresenceConnection() {
\t\tpresenceGeneration += 1
\t\tinFlight = false
\t\tlastSentAt = 0
\t\tlastTitle = \"\"
\t}

\tprivate func presenceCompleted(success: Bool, retryable: Bool, retryAfter: TimeInterval, generation: Int) {
\t\tguard generation == presenceGeneration else { return }
\t\tinFlight = false""")


replace("\tpublic func clearPlayback() {\n\t\tpresenceGeneration += 1", "\tpublic func clearPlayback() {\n\t\tpresenceGeneration += 1\n\t\tinFlight = false")
replace("\tprivate func stopUpdates() async {\n\t\tprint", "\tprivate func stopUpdates() async {\n\t\tpresenceGeneration += 1\n\t\tinFlight = false\n\t\tretryWork?.cancel()\n\t\tprint")

# Guard invalid playback positions and omit timestamps for unknown duration.
start = find_required("\t\t// Convert all times to milliseconds")
end = find_required("\n\t\t// Create context for cleanup", start)
source = source[:start] + """\t\tif duration.isFinite && duration > 0 && duration < 86400 && currentTime.isFinite {
\t\t\tlet now = Date().timeIntervalSince1970
\t\t\tlet position = min(max(currentTime, 0), duration)
\t\t\tlet start = max(0, now - position)
\t\t\tDiscord_ActivityTimestamps_SetStart(&timestamps, UInt64(start * 1000))
\t\t\tDiscord_ActivityTimestamps_SetEnd(&timestamps, UInt64((start + duration) * 1000))
\t\t\tDiscord_Activity_SetTimestamps(&activity, &timestamps)
\t\t}
""" + source[end:]


# Keep retry/deduplication decisions in portable Swift exercised by tests.
policy = (Path(__file__).parent / "PresencePolicy.swift").read_text()
replace("@MainActor\npublic final class DiscordManager", policy + "\n@MainActor\npublic final class DiscordManager")
replace("""\t\tlet seeked = lastSentAt > 0 && abs(info.currentTime - (lastCurrentTime + elapsed)) > 3
\t\tguard lastSentAt == 0 || (elapsed >= minimumSendInterval &&
\t\t\t(changed || seeked || elapsed >= refreshInterval)) else { return }""", """\t\tguard IRPCPresencePolicy.shouldSend(lastSentAt: lastSentAt, now: now, changed: changed,
\t\t\tpreviousPosition: lastCurrentTime, position: info.currentTime) else { return }""")
replace("""\t\t\tlet exponential = min(300.0, pow(2.0, Double(min(retryAttempt, 8))))
\t\t\tlet serverDelay = retryAfter.isFinite ? max(0, retryAfter) : 0
\t\t\tlet delay = max(serverDelay, exponential) + Double.random(in: 0...1)""", """\t\t\tlet delay = IRPCPresencePolicy.retryDelay(attempt: retryAttempt, retryAfter: retryAfter, jitter: Double.random(in: 0...1))""")
replace("\t\tlet delay = min(300.0, pow(2.0, Double(min(reconnectAttempt, 8)))) + Double.random(in: 0...1)", "\t\tlet delay = IRPCPresencePolicy.retryDelay(attempt: reconnectAttempt, retryAfter: 0, jitter: Double.random(in: 0...1))")


replace("} else if retryable && isRunning && currentPlaybackInfo != nil {", "} else if IRPCPresencePolicy.shouldRetryPresence(retryable: retryable, running: isRunning, hasPlayback: currentPlaybackInfo != nil) {")
replace("guard reconnectWork == nil, !isAuthorizing, !sdkReconnectInProgress, loadExistingToken() != nil else { return }", "guard IRPCPresencePolicy.shouldReconnect(pending: reconnectWork != nil, authorizing: isAuthorizing, sdkManaged: sdkReconnectInProgress, hasToken: loadExistingToken() != nil) else { return }")


# The pinned native SDK validates Playing activities; Listening is available
# only as an explicit comparison test, never as the production default.
replace("Discord_Activity_SetType(&activity, Discord_ActivityTypes_Listening)", "Discord_Activity_SetType(&activity, diagnosticListening ? Discord_ActivityTypes_Listening : Discord_ActivityTypes_Playing)")
replace("\tprivate var inFlight = false", "\tprivate var diagnosticListening = false\n\tprivate var inFlight = false")
replace("\tpublic func updateCurrentPlayback(", """\tpublic func setDiagnosticListening(_ enabled: Bool) {
\t\tdiagnosticListening = enabled
\t\tlastTitle = \"\"
\t}

\tpublic func updateCurrentPlayback(""")
replace("\t\tlet sentAt: TimeInterval\n", "\t\tlet sentAt: TimeInterval\n\t\tlet activityType: String\n")
replace("\t\t\tsentAt: ProcessInfo.processInfo.systemUptime,", "\t\t\tsentAt: ProcessInfo.processInfo.systemUptime,\n\t\t\tactivityType: diagnosticListening ? \"Listening\" : \"Playing\",")
replace("\t\t\t\tlet latency = ProcessInfo.processInfo.systemUptime - context.sentAt", """\t\t\t\tlet type = result.map { Int(Discord_ClientResult_Type($0).rawValue) } ?? -1
\t\t\t\tlet code = result.map { Int(Discord_ClientResult_ErrorCode($0)) } ?? 0
\t\t\t\tvar nativeError = Discord_String()
\t\t\t\tvar description = result == nil ? \"SDK returned no result\" : \"\"
\t\t\t\tif let result = result {
\t\t\t\t\tDiscord_ClientResult_Error(result, &nativeError)
\t\t\t\t\tif let ptr = nativeError.ptr {
\t\t\t\t\t\tdescription = String(bytes: UnsafeRawBufferPointer(start: ptr, count: Int(nativeError.size)), encoding: .utf8) ?? \"Invalid SDK error encoding\"
\t\t\t\t\t\tDiscord_Free(ptr)
\t\t\t\t\t}
\t\t\t\t}
\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))
\t\t\t\tlet latency = ProcessInfo.processInfo.systemUptime - context.sentAt""")
replace("\t\t\t\tlet generation = context.generation\n\t\t\t\tTask", "\t\t\t\tlet generation = context.generation\n\t\t\t\tlet activityType = context.activityType\n\t\t\t\tTask")
replace('userInfo: ["event": "presence", "success": success, "status": status, "latency": latency]', 'userInfo: ["event": "presence", "success": success, "status": status, "latency": latency, "nativeType": type, "code": code, "description": description, "retryable": retryable, "retryAfter": retryAfter, "activityType": activityType]')
if source.count('userInfo: ["event": "retry"]') != 2:
    raise SystemExit("Unexpected SDK retry event count")
source = source.replace('userInfo: ["event": "retry"]', 'userInfo: ["event": "retry", "delay": delay]')
# Do not pass local/unsupported URLs into Discord validation.
replace('return urlString.count >= 1 && urlString.count <= 256', 'return url.scheme?.lowercased() == "https" && !urlString.isEmpty && urlString.utf8.count <= 256')
# The SDK documents a maximum length of 128 for the artwork tooltip.
replace('makeDiscordString(from: "\\(title) by \\(artist)")', 'makeDiscordString(from: String("\\(title) by \\(artist)".prefix(128)))')
replace("@MainActor\npublic final class DiscordManager", redaction_path.read_text() + "\n@MainActor\npublic final class DiscordManager")


replace("\t\tlet activityType: String\n", "\t\tlet activityType: String\n\t\tlet privateTitle: String\n\t\tlet privateArtist: String\n")
replace("\t\t\tactivityType: diagnosticListening ? \"Listening\" : \"Playing\",", "\t\t\tactivityType: diagnosticListening ? \"Listening\" : \"Playing\",\n\t\t\tprivateTitle: title,\n\t\t\tprivateArtist: artist,")
replace("\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))", """\t\t\t\tif !context.privateTitle.isEmpty { description = description.replacingOccurrences(of: context.privateTitle, with: \"[track]\") }
\t\t\t\tif !context.privateArtist.isEmpty { description = description.replacingOccurrences(of: context.privateArtist, with: \"[artist]\") }
\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))""")
replace('userInfo: ["event": "status", "status": statusName]', 'userInfo: ["event": "status", "status": statusName, "error": Int(error.rawValue), "detail": Int(errorDetail)]')


# Discord validates field lengths in UTF-8 bytes.
replace('let detailsPtr = makeStringBuffer(from: title).ptr', 'let safeTitle = IRPCPresencePolicy.activityText(title, minimumBytes: 2)\n\t\tlet detailsPtr = makeStringBuffer(from: safeTitle).ptr')
replace('detailsStr.size = Int(Int32(title.utf8.count))', 'detailsStr.size = safeTitle.utf8.count')
replace('let statePtr = makeStringBuffer(from: "by \\(artist)").ptr', 'let safeState = IRPCPresencePolicy.activityText("by \\(artist)", minimumBytes: 2)\n\t\tlet statePtr = makeStringBuffer(from: safeState).ptr')
replace('stateStr.size = Int(Int32(("by \\(artist)").utf8.count))', 'stateStr.size = safeState.utf8.count')
replace('makeDiscordString(from: String("\\(title) by \\(artist)".prefix(128)))', 'makeDiscordString(from: IRPCPresencePolicy.activityText("\\(title) by \\(artist)", minimumBytes: 2))')


# Correlate explicit diagnostic activities with their own callbacks only.
replace("\t\tlet activityType: String\n", "\t\tlet activityType: String\n\t\tlet diagnosticID: String\n")
replace("\t\t\tactivityType: diagnosticListening ? \"Listening\" : \"Playing\",", "\t\t\tactivityType: diagnosticListening ? \"Listening\" : \"Playing\",\n\t\t\tdiagnosticID: id.hasPrefix(\"irpc-diagnostic-\") ? id : \"\",")
replace("\t\t\t\tlet activityType = context.activityType\n", "\t\t\t\tlet activityType = context.activityType\n\t\t\t\tlet diagnosticID = context.diagnosticID\n")
replace('"activityType": activityType]', '"activityType": activityType, "diagnosticID": diagnosticID]')


# Forward bounded, redacted warning/error text, not raw SDK logs.
replace('print("[Discord \\(severityStr)] SDK event (details suppressed)")', """if severity == Discord_LoggingSeverity_Warning || severity == Discord_LoggingSeverity_Error {
\t\t\t\t\tlet safe = IRPCRedaction.sanitize(String(messageStr.prefix(1000)))
\t\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\t\tuserInfo: [\"event\": \"sdkLog\", \"severity\": severityStr, \"message\": safe])
\t\t\t\t}""")


replace("\t\t\t\tlet latency = ProcessInfo.processInfo.systemUptime - context.sentAt", "\t\t\t\tlet safeDescription = description\n\t\t\t\tlet latency = ProcessInfo.processInfo.systemUptime - context.sentAt")
replace('"description": description,', '"description": safeDescription,')


# Optional artist image is resolved by the app and never delays metadata.
replace("\tprivate var diagnosticListening = false", "\tprivate var artistArtworkURL: URL?\n\tprivate var diagnosticListening = false")
replace("\t\tlet hoverPtr: UnsafeMutablePointer<UInt8>?\n", "\t\tlet hoverPtr: UnsafeMutablePointer<UInt8>?\n\t\tlet artistPtr: UnsafeMutablePointer<UInt8>?\n")
replace("\t\t\t\t\tcontext.hoverPtr?.deallocate()", "\t\t\t\t\tcontext.hoverPtr?.deallocate()\n\t\t\t\t\tcontext.artistPtr?.deallocate()")
replace("\t\tvar hoverPtr: UnsafeMutablePointer<UInt8>?\n", "\t\tvar hoverPtr: UnsafeMutablePointer<UInt8>?\n\t\tvar artistPtr: UnsafeMutablePointer<UInt8>?\n")
replace("\t\t// Add assets to activity", """\t\tif let url = artistArtworkURL, validateAssetURL(url) {
\t\t\tvar small = makeDiscordString(from: url.absoluteString)
\t\t\tartistPtr = small.ptr
\t\t\tDiscord_ActivityAssets_SetSmallImage(&assets, &small)
\t\t}

\t\t// Add assets to activity""")
replace("\t\t\thoverPtr: hoverPtr\n\t\t)", "\t\t\thoverPtr: hoverPtr,\n\t\t\tartistPtr: artistPtr\n\t\t)")
replace("\tpublic func setDiagnosticListening(_ enabled: Bool) {", """\tpublic func setArtistArtworkURL(_ url: URL?) {
\t\tguard artistArtworkURL != url else { return }
\t\tartistArtworkURL = url
\t\tlastTitle = \"\"
\t}

\tpublic func setDiagnosticListening(_ enabled: Bool) {""")


# Comparison tests omit images unless specifically testing asset submission.
replace("\tprivate var diagnosticListening = false", "\tprivate var diagnosticImagesEnabled = true\n\tprivate var diagnosticListening = false")
replace("\t\tif let url = artistArtworkURL, validateAssetURL(url) {", "\t\tif diagnosticImagesEnabled, let url = artistArtworkURL, validateAssetURL(url) {")
replace("\tpublic func setDiagnosticListening(_ enabled: Bool) {", """\tpublic func setDiagnosticImagesEnabled(_ enabled: Bool) {
\t\tdiagnosticImagesEnabled = enabled
\t\tlastTitle = \"\"
\t}

\tpublic func setDiagnosticListening(_ enabled: Bool) {""")
# The elapsed calculation moved into the shared policy.
replace("\t\tlet elapsed = now - lastSentAt\n\t\tlet changed", "\t\tlet changed")


# Do not periodically replay permanent validation/auth failures. A new track,
# changed image, reconnect or an explicit manual refresh can try again.
replace("\tprivate var inFlight = false", "\tprivate var blockedAfterFailure = false\n\tprivate var inFlight = false")
replace("\t\tguard isRunning, isAuthenticated, isReady, !inFlight,", "\t\tguard isRunning, isAuthenticated, isReady, !inFlight, !blockedAfterFailure,")
replace("\t\tcurrentPlaybackInfo = (id, title, artist, duration, currentTime, artworkURL)\n\t\tpublishIfNeeded()", """\t\tif let old = currentPlaybackInfo {
\t\t\tif old.id != id || old.title != title || old.artist != artist || old.duration != duration || old.artworkURL != artworkURL {
\t\t\t\tblockedAfterFailure = false
\t\t\t}
\t\t} else { blockedAfterFailure = false }
\t\tcurrentPlaybackInfo = (id, title, artist, duration, currentTime, artworkURL)
\t\tpublishIfNeeded()""")
replace("\tprivate func invalidatePresenceConnection() {\n", "\tprivate func invalidatePresenceConnection() {\n\t\tblockedAfterFailure = false\n")
replace("\tpublic func clearPlayback() {\n", "\tpublic func clearPlayback() {\n\t\tblockedAfterFailure = false\n")
replace("\t\t\tDispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)\n\t\t}\n\t}\n\n\tpublic func clearPlayback()", """\t\t\tDispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
\t\t} else {
\t\t\tlet current = currentPlaybackInfo
\t\t\tlet changed = current?.id != lastId || current?.title != lastTitle ||
\t\t\t\tcurrent?.artist != lastArtist || current?.artworkURL != lastArtwork
\t\t\tif changed { lastTitle = \"\" } else { blockedAfterFailure = true }
\t\t}
\t}

\tpublic func clearPlayback()""")
replace("\tpublic func setArtistArtworkURL(_ url: URL?) {", """\tpublic func requestPresenceRefresh() {
\t\tblockedAfterFailure = false
\t\tlastSentAt = 0
\t\tpublishIfNeeded()
\t}

\tpublic func setArtistArtworkURL(_ url: URL?) {""")
replace("\t\tartistArtworkURL = url\n", "\t\tartistArtworkURL = url\n\t\tblockedAfterFailure = false\n")
replace("\t\tdiagnosticImagesEnabled = enabled\n", "\t\tdiagnosticImagesEnabled = enabled\n\t\tblockedAfterFailure = false\n")
replace("\t\tdiagnosticListening = enabled\n", "\t\tdiagnosticListening = enabled\n\t\tblockedAfterFailure = false\n")


# iRPC presentation uses the bundled, documented C activity API. This SDK
# accepts Playing in production; its Listening comparison remains diagnostic.
replace("\tprivate var artistArtworkURL: URL?", """\tprivate var presentationHeaderSong = false
\tprivate var presentationLogo = true
\tprivate var presentationTimestamps = true
\tprivate var presentationAppleButton = true
\tprivate var presentationIRPCButton = true
\tprivate var presentationPaused = false
\tprivate var presentationSongURL: URL?
\tprivate var artistArtworkURL: URL?""")
replace("\tpublic func requestPresenceRefresh() {", """\tpublic func setPresencePresentation(headerSong: Bool, logo: Bool, timestamps: Bool,
\t\tappleButton: Bool, irpcButton: Bool, songURL: URL?, paused: Bool) {
\t\tlet safeURL = IRPCPresencePolicy.appleMusicSongURL(songURL)
\t\tguard headerSong != presentationHeaderSong || logo != presentationLogo ||
\t\t\ttimestamps != presentationTimestamps || appleButton != presentationAppleButton ||
\t\t\tirpcButton != presentationIRPCButton || paused != presentationPaused ||
\t\t\tsafeURL != presentationSongURL else { return }
\t\tpresentationHeaderSong = headerSong
\t\tpresentationLogo = logo
\t\tpresentationTimestamps = timestamps
\t\tpresentationAppleButton = appleButton
\t\tpresentationIRPCButton = irpcButton
\t\tpresentationSongURL = safeURL
\t\tpresentationPaused = paused
\t\tblockedAfterFailure = false
\t\tlastTitle = \"\"
\t}

\tpublic func requestPresenceRefresh() {""")
replace("\t\tblockedAfterFailure = false\n\t\tlastSentAt = 0\n\t\tpublishIfNeeded()\n\t}\n\n\tpublic func setArtistArtworkURL", "\t\tblockedAfterFailure = false\n\t\tguard !inFlight else { return }\n\t\tlastSentAt = 0\n\t\tpublishIfNeeded()\n\t}\n\n\tpublic func setArtistArtworkURL")
replace("previousPosition: lastCurrentTime, position: info.currentTime) else { return }", "previousPosition: lastCurrentTime, position: info.currentTime, paused: presentationPaused) else { return }")
replace("\t\tif diagnosticImagesEnabled, let url = artistArtworkURL, validateAssetURL(url) {\n\t\t\tvar small = makeDiscordString(from: url.absoluteString)", "\t\tif diagnosticImagesEnabled && presentationLogo {\n\t\t\tvar small = makeDiscordString(from: \"apple_music\")")
replace('let namePtr = makeStringBuffer(from: "Apple Music").ptr', 'let displayName = IRPCPresencePolicy.activityText(presentationHeaderSong ? title : artist, minimumBytes: 2)\n\t\tlet namePtr = makeStringBuffer(from: displayName).ptr')
replace('nameStr.size = "Apple Music".utf8.count', 'nameStr.size = displayName.utf8.count')
replace('let safeState = IRPCPresencePolicy.activityText("by \\(artist)", minimumBytes: 2)', 'let safeState = IRPCPresencePolicy.activityText(presentationPaused ? "Paused · \\(artist)" : artist, minimumBytes: 2)')
replace("""\t\tif duration.isFinite && duration > 0 && duration < 86400 && currentTime.isFinite {
\t\t\tlet now = Date().timeIntervalSince1970
\t\t\tlet position = min(max(currentTime, 0), duration)
\t\t\tlet start = max(0, now - position)
\t\t\tDiscord_ActivityTimestamps_SetStart(&timestamps, UInt64(start * 1000))
\t\t\tDiscord_ActivityTimestamps_SetEnd(&timestamps, UInt64((start + duration) * 1000))
\t\t\tDiscord_Activity_SetTimestamps(&activity, &timestamps)
\t\t}""", """\t\tif let bounds = IRPCPresencePolicy.timestampBounds(now: Date().timeIntervalSince1970,
\t\t\tposition: currentTime, duration: duration, paused: presentationPaused, enabled: presentationTimestamps) {
\t\t\tDiscord_ActivityTimestamps_SetStart(&timestamps, bounds.start)
\t\t\tDiscord_ActivityTimestamps_SetEnd(&timestamps, bounds.end)
\t\t\tDiscord_Activity_SetTimestamps(&activity, &timestamps)
\t\t}""")
replace("\t\tlet artistPtr: UnsafeMutablePointer<UInt8>?\n", "\t\tlet artistPtr: UnsafeMutablePointer<UInt8>?\n\t\tlet buttonBuffers: [UnsafeMutablePointer<UInt8>]\n")
replace("\t\t\t\t\tcontext.artistPtr?.deallocate()", "\t\t\t\t\tcontext.artistPtr?.deallocate()\n\t\t\t\t\tfor ptr in context.buttonBuffers { ptr.deallocate() }")
replace("\t\t// Create context for cleanup", """\t\tvar buttonBuffers: [UnsafeMutablePointer<UInt8>] = []
\t\tfunc addButton(_ label: String, _ url: String) {
\t\t\tvar button = Discord_ActivityButton()
\t\t\tDiscord_ActivityButton_Init(&button)
\t\t\tdefer { Discord_ActivityButton_Drop(&button) }
\t\t\tlet labelBuffer = makeStringBuffer(from: label)
\t\t\tlet urlBuffer = makeStringBuffer(from: url)
\t\t\tbuttonBuffers.append(labelBuffer.ptr)
\t\t\tbuttonBuffers.append(urlBuffer.ptr)
\t\t\tvar labelValue = Discord_String()
\t\t\tlabelValue.ptr = labelBuffer.ptr
\t\t\tlabelValue.size = Int(labelBuffer.size)
\t\t\tvar urlValue = Discord_String()
\t\t\turlValue.ptr = urlBuffer.ptr
\t\t\turlValue.size = Int(urlBuffer.size)
\t\t\tDiscord_ActivityButton_SetLabel(&button, labelValue)
\t\t\tDiscord_ActivityButton_SetUrl(&button, urlValue)
\t\t\tDiscord_Activity_AddButton(&activity, &button)
\t\t}
\t\tif presentationAppleButton, let url = presentationSongURL {
\t\t\taddButton(\"Listen on Apple Music\", url.absoluteString)
\t\t}
\t\tif presentationIRPCButton { addButton(\"Get iRPC\", \"https://github.com/carteraccs/irpc\") }

\t\t// Create context for cleanup""")
replace("\t\t\tartistPtr: artistPtr\n\t\t)", "\t\t\tartistPtr: artistPtr,\n\t\t\tbuttonBuffers: buttonBuffers\n\t\t)")


# Avoid periodic submissions using stale playback positions. Coalesce track and
# option changes behind the minimum interval instead of losing the last change.
replace("\tprivate var retryWork: DispatchWorkItem?", "\tprivate var throttleWork: DispatchWorkItem?\n\tprivate var retryWork: DispatchWorkItem?")
replace("""\t\tguard IRPCPresencePolicy.shouldSend(lastSentAt: lastSentAt, now: now, changed: changed,
\t\t\tpreviousPosition: lastCurrentTime, position: info.currentTime, paused: presentationPaused) else { return }""", """\t\tguard IRPCPresencePolicy.shouldSend(lastSentAt: lastSentAt, now: now, changed: changed,
\t\t\tpreviousPosition: lastCurrentTime, position: info.currentTime, paused: presentationPaused) else {
\t\t\tif changed && throttleWork == nil {
\t\t\t\tlet delay = max(0.05, 4 - max(0, now - lastSentAt))
\t\t\t\tlet work = DispatchWorkItem { [weak self] in
\t\t\t\t\tself?.throttleWork = nil
\t\t\t\t\tself?.publishIfNeeded()
\t\t\t\t}
\t\t\t\tthrottleWork = work
\t\t\t\tDispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
\t\t\t}
\t\t\treturn
\t\t}""")
replace("\t\tlastId = info.id\n", "\t\tthrottleWork?.cancel()\n\t\tthrottleWork = nil\n\t\tlastId = info.id\n")
replace("\tpublic func clearPlayback() {\n\t\tblockedAfterFailure", "\tpublic func clearPlayback() {\n\t\tthrottleWork?.cancel()\n\t\tthrottleWork = nil\n\t\tblockedAfterFailure")
replace("\tprivate func stopUpdates() async {\n", "\tprivate func stopUpdates() async {\n\t\tthrottleWork?.cancel()\n\t\tthrottleWork = nil\n")
replace("""\t\t// A periodic fallback; normal track changes are handled by updateCurrentPlayback.
\t\tupdateTimer = Timer.scheduledTimer(withTimeInterval: presenceUpdateInterval, repeats: true) { [weak self] _ in
\t\t\tTask { @MainActor in
\t\t\t\tself?.publishIfNeeded()
\t\t\t}
\t\t}""", "\t\t// Playback events and a bounded one-shot throttle drive updates.")


# Account for time spent waiting on the send throttle or rate limit.
replace("\tprivate var presentationPaused = false", "\tprivate var playbackObservedAt: TimeInterval = 0\n\tprivate var presentationPaused = false")
replace("\t\tcurrentPlaybackInfo = (id, title, artist, duration, currentTime, artworkURL)\n\t\tpublishIfNeeded()", "\t\tcurrentPlaybackInfo = (id, title, artist, duration, currentTime, artworkURL)\n\t\tplaybackObservedAt = ProcessInfo.processInfo.systemUptime\n\t\tpublishIfNeeded()")
replace("\t\tlet changed = info.id != lastId", "\t\tlet position = IRPCPresencePolicy.estimatedPosition(position: info.currentTime, duration: info.duration, elapsed: now - playbackObservedAt, paused: presentationPaused)\n\t\tlet changed = info.id != lastId")
replace("previousPosition: lastCurrentTime, position: info.currentTime, paused: presentationPaused)", "previousPosition: lastCurrentTime, position: position, paused: presentationPaused)")
replace("\t\tlastCurrentTime = info.currentTime\n", "\t\tlastCurrentTime = position\n")
replace("\t\t\tawait self.updateRichPresence(id: current.id, title: current.title, artist: current.artist,\n\t\t\t\tduration: current.duration, currentTime: current.currentTime, artworkURL: current.artworkURL)", """\t\t\tlet adjusted = IRPCPresencePolicy.estimatedPosition(position: current.currentTime, duration: current.duration,
\t\t\t\telapsed: ProcessInfo.processInfo.systemUptime - self.playbackObservedAt, paused: self.presentationPaused)
\t\t\tawait self.updateRichPresence(id: current.id, title: current.title, artist: current.artist,
\t\t\t\tduration: current.duration, currentTime: adjusted, artworkURL: current.artworkURL)""")


# Manual refresh clears permanent failures without bypassing the send interval.
replace("""\tpublic func requestPresenceRefresh() {
\t\tblockedAfterFailure = false
\t\tguard !inFlight else { return }
\t\tlastSentAt = 0
\t\tpublishIfNeeded()
\t}""", """\tpublic func requestPresenceRefresh() {
\t\tblockedAfterFailure = false
\t\tlastTitle = \"\"
\t\tguard !inFlight else { return }
\t\tpublishIfNeeded()
\t}""")


# No asset key is assumed to exist. Recover image-specific validation errors
# by excluding the offending reference and retrying through the normal throttle.
replace("\tprivate var presentationHeaderSong = false", """\tprivate var configuredLargeImage = \"\"
\tprivate var configuredSmallImage = \"\"
\tprivate var configuredFallbackImage = \"\"
\tprivate var rejectedLargeImages: Set<String> = []
\tprivate var rejectedSmallImages: Set<String> = []
\tprivate var presentationHeaderSong = false""")
replace("\tpublic func setPresencePresentation(headerSong: Bool", """\tpublic func setImageConfiguration(large: String, small: String, fallback: String) {
\t\tlet large = IRPCPresencePolicy.imageReference(large) ?? \"\"
\t\tlet small = IRPCPresencePolicy.imageReference(small) ?? \"\"
\t\tlet fallback = IRPCPresencePolicy.imageReference(fallback) ?? \"\"
\t\tguard large != configuredLargeImage || small != configuredSmallImage || fallback != configuredFallbackImage else { return }
\t\tconfiguredLargeImage = large
\t\tconfiguredSmallImage = small
\t\tconfiguredFallbackImage = fallback
\t\trejectedLargeImages.removeAll()
\t\trejectedSmallImages.removeAll()
\t\tblockedAfterFailure = false
\t\tlastTitle = \"\"
\t}

\tpublic func setPresencePresentation(headerSong: Bool""")
replace("\t\tlet buttonBuffers: [UnsafeMutablePointer<UInt8>]\n", "\t\tlet buttonBuffers: [UnsafeMutablePointer<UInt8>]\n\t\tlet sentLarge: String?\n\t\tlet sentSmall: String?\n")
replace("\t\t\t\tlet diagnosticID = context.diagnosticID\n", "\t\t\t\tlet diagnosticID = context.diagnosticID\n\t\t\t\tlet sentLarge = context.sentLarge\n\t\t\t\tlet sentSmall = context.sentSmall\n")
replace("retryAfter: retryAfter, generation: generation)", "retryAfter: retryAfter, generation: generation, errorType: type, description: safeDescription, sentLarge: sentLarge, sentSmall: sentSmall)")
replace("\tprivate func presenceCompleted(success: Bool, retryable: Bool, retryAfter: TimeInterval, generation: Int) {", "\tprivate func presenceCompleted(success: Bool, retryable: Bool, retryAfter: TimeInterval, generation: Int, errorType: Int, description: String, sentLarge: String?, sentSmall: String?) {")
replace("\t\tinFlight = false\n\t\tif success {", """\t\tinFlight = false
\t\tif !success {
\t\t\tlet recovery = IRPCPresencePolicy.imageRecovery(errorType: errorType, description: description,
\t\t\t\thasLarge: sentLarge != nil, hasSmall: sentSmall != nil)
\t\t\tif recovery != .none {
\t\t\t\tif (recovery == .large || recovery == .both), let value = sentLarge { rejectedLargeImages.insert(value) }
\t\t\t\tif (recovery == .small || recovery == .both), let value = sentSmall { rejectedSmallImages.insert(value) }
\t\t\t\tblockedAfterFailure = false
\t\t\t\tlastTitle = \"\"
\t\t\t\tlet delay = max(0, 4 - (ProcessInfo.processInfo.systemUptime - lastSentAt))
\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\tuserInfo: [\"event\": \"retry\", \"delay\": delay])
\t\t\t\tpublishIfNeeded()
\t\t\t\treturn
\t\t\t}
\t\t}
\t\tif success {""")
a = find_required("\t\t// Use resolved artwork without waiting on the catalog.")
b = find_required("\n\t\t// Add assets to activity", a)
source = source[:a] + """\t\t// Prefer a configured large image, then current artwork, then fallback.
\t\tlet candidates = [IRPCPresencePolicy.imageReference(configuredLargeImage),
\t\t\tartworkURL.flatMap { validateAssetURL($0) ? $0.absoluteString : nil },
\t\t\tIRPCPresencePolicy.imageReference(configuredFallbackImage)]
\t\tlet sentLarge = candidates.compactMap { $0 }.first { !rejectedLargeImages.contains($0) }
\t\tlet smallCandidate = diagnosticImagesEnabled && presentationLogo ? IRPCPresencePolicy.imageReference(configuredSmallImage) : nil
\t\tlet sentSmall = smallCandidate.flatMap { rejectedSmallImages.contains($0) ? nil : $0 }
\t\tif let value = sentLarge {
\t\t\tvar large = makeDiscordString(from: value)
\t\t\tvar hover = makeDiscordString(from: IRPCPresencePolicy.activityText(\"\\(title) by \\(artist)\", minimumBytes: 2))
\t\t\tartworkPtr = large.ptr
\t\t\thoverPtr = hover.ptr
\t\t\tDiscord_ActivityAssets_SetLargeImage(&assets, &large)
\t\t\tDiscord_ActivityAssets_SetLargeText(&assets, &hover)
\t\t}
\t\tif let value = sentSmall {
\t\t\tvar small = makeDiscordString(from: value)
\t\t\tartistPtr = small.ptr
\t\t\tDiscord_ActivityAssets_SetSmallImage(&assets, &small)
\t\t}
""" + source[b:]
replace("\t\t\tbuttonBuffers: buttonBuffers\n", "\t\t\tbuttonBuffers: buttonBuffers,\n\t\t\tsentLarge: sentLarge,\n\t\t\tsentSmall: sentSmall\n")


# Scope persisted OAuth tokens without changing the existing SwiftData schema.
replace("\tprivate var applicationId: UInt64", "\tprivate var isShutDown = false\n\tprivate var requiresReauthorization = false\n\tprivate var applicationId: UInt64")
replace("\tprivate func loadExistingToken() -> DiscordToken? {", """\tpublic func hasStoredToken() -> Bool { loadExistingToken() != nil }

\tprivate func tokenMatchesApplication(_ token: DiscordToken) -> Bool {
\t\tIRPCPresencePolicy.tokenBelongs(tokenID: token.tokenId, applicationID: applicationId)
\t}

\tprivate func loadExistingToken() -> DiscordToken? {""")
replace("\t\tdescriptor.fetchLimit = 1\n\n\t\tdo {\n\t\t\tlet tokens = try context.fetch(descriptor)", "\t\tdo {\n\t\t\tlet tokens = try context.fetch(descriptor)")
replace("\t\t\treturn tokens.first\n", "\t\t\treturn tokens.first(where: tokenMatchesApplication)\n")
replace("\t\t\t\tfor token in existingTokens {\n\t\t\t\t\tprint", "\t\t\t\tfor token in existingTokens where tokenMatchesApplication(token) {\n\t\t\t\t\tprint")
replace("\t\t\t\t// Save new token\n\t\t\t\tcontext.insert(token)", "\t\t\t\ttoken.tokenId = \"app:\\(applicationId):\\(UUID().uuidString)\"\n\t\t\t\t// Save new token\n\t\t\t\tcontext.insert(token)")
replace("\t\t\tguard let context = modelContext else {\n\t\t\t\tprint(\"❌ No ModelContext available\")", "\t\t\tguard !isShutDown, let context = modelContext else {\n\t\t\t\tprint(\"❌ No ModelContext available\")")
replace("\tpublic func authorize() {\n\t\tguard let client", "\tpublic func authorize() {\n\t\tguard !isShutDown else { return }\n\t\trequiresReauthorization = false\n\t\tguard let client")
replace("\t\tguard IRPCPresencePolicy.shouldReconnect(pending:", "\t\tguard !isShutDown && !requiresReauthorization else { return }\n\t\tguard IRPCPresencePolicy.shouldReconnect(pending:")
replace("\tpublic func setupWithExistingToken() async {\n\t\tawait MainActor.run {", "\tpublic func setupWithExistingToken() async {\n\t\tawait MainActor.run {\n\t\t\tguard !isShutDown && !requiresReauthorization else { return }")
# A replaced status callback releases its retained context. Guard delayed work.
replace("\t\tDiscord_Client_SetStatusChangedCallback(client, statusCallback, nil, userDataPtr)", """\t\tlet releaseStatus: Discord_FreeFn = { pointer in
\t\t\tif let pointer = pointer { Unmanaged<DiscordManager>.fromOpaque(pointer).release() }
\t\t}
\t\tDiscord_Client_SetStatusChangedCallback(client, statusCallback, releaseStatus, userDataPtr)""")
replace("\t\tTask { @MainActor in\n\t\t\tmanager.sdkReconnectInProgress", "\t\tTask { @MainActor in\n\t\t\tguard !manager.isShutDown else { return }\n\t\t\tmanager.sdkReconnectInProgress")
replace("\t\t\t\tTask { @MainActor in\n\t\t\t\t\tNotificationCenter.default.post", "\t\t\t\tTask { @MainActor in\n\t\t\t\t\tguard !manager.isShutDown else { return }\n\t\t\t\t\tNotificationCenter.default.post")
# Reject permanent refresh failures rather than repeatedly reconnecting an expired session.
replace("\tprivate let tokenCallback: Discord_Client_TokenExchangeCallback = {\n\t\tresult, token, refreshToken, tokenType, expiresIn, scope, userData in\n\t\tlet manager = Unmanaged<DiscordManager>.fromOpaque(userData!).takeUnretainedValue()", """\tprivate let tokenCallback: Discord_Client_TokenExchangeCallback = {
\t\tresult, token, refreshToken, tokenType, expiresIn, scope, userData in
\t\tlet manager = Unmanaged<DiscordManager>.fromOpaque(userData!).takeUnretainedValue()
\t\tlet success = result.map { Discord_ClientResult_Successful($0) } ?? false
\t\tlet retryable = result.map { Discord_ClientResult_Retryable($0) } ?? true
\t\tguard success else {
\t\t\tTask { @MainActor in
\t\t\t\tguard !manager.isShutDown else { return }
\t\t\t\tmanager.requiresReauthorization = !retryable
\t\t\t\tmanager.handleError(retryable ? \"Discord token refresh failed; retrying connection.\" : \"Discord session expired. Connect the account again.\")
\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": !retryable])
\t\t\t\tif retryable { DispatchQueue.main.async { manager.scheduleReconnect() } }
\t\t\t}
\t\t\treturn
\t\t}""")
# Stop the old client before installing another, including reconnect work.
start = find_required("\t/// Call this method to manually release resources")
end = find_required("\n\tdeinit {", start)
source = source[:start] + """\t/// Disconnect this client and cancel pending reconnect/presence work.
\tpublic func shutdown() {
\t\tguard !isShutDown else { return }
\t\tisShutDown = true
\t\tisRunning = false
\t\tpresenceGeneration += 1
\t\tthrottleWork?.cancel()
\t\tretryWork?.cancel()
\t\treconnectWork?.cancel()
\t\tupdateTimer?.invalidate()
\t\tcurrentPlaybackInfo = nil
\t\tclearRichPresence()
\t\tif let client = getClient() {
\t\t\tDiscord_Client_SetStatusChangedCallback(client, nil, nil, nil)
\t\t\tDiscord_Client_Disconnect(client)
\t\t}
\t\tisReady = false
\t\tisAuthenticated = false
\t}
""" + source[end:]
start = find_required("\t\t\t// Clear presence without callback")
end = find_required("\t\t\tDiscord_Client_Drop(clientToCleanup)", start)
source = source[:start] + source[end:]


# Consume SDK token update results before connecting, and release callback
# contexts when the SDK finishes each one-shot authentication operation.
replace("\tpublic init(applicationId: UInt64) {", """\tprivate static let releaseManager: Discord_FreeFn = { pointer in
\t\tif let pointer = pointer { Unmanaged<DiscordManager>.fromOpaque(pointer).release() }
\t}

\tprivate static let tokenUpdateCallback: Discord_Client_UpdateTokenCallback = { result, userData in
\t\tguard let userData = userData else { return }
\t\tlet manager = Unmanaged<DiscordManager>.fromOpaque(userData).takeUnretainedValue()
\t\tlet success = result.map { Discord_ClientResult_Successful($0) } ?? false
\t\tlet retryable = result.map { Discord_ClientResult_Retryable($0) } ?? true
\t\tTask { @MainActor in
\t\t\tguard !manager.isShutDown else { return }
\t\t\tif success {
\t\t\t\tDiscord_Client_Connect(manager.getClient())
\t\t\t} else {
\t\t\t\tmanager.requiresReauthorization = !retryable
\t\t\t\tmanager.handleError(retryable ? \"Discord session update failed; retrying.\" : \"Discord session is invalid. Connect the account again.\")
\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": !retryable])
\t\t\t\tif retryable { DispatchQueue.main.async { manager.scheduleReconnect() } }
\t\t\t}
\t\t}
\t}

\tpublic init(applicationId: UInt64) {""")
# Replace the three original callbacks, but not the authorization callback.
import re
pattern = r'\{ result, userData in\s*(?:print\([^\n]*\)\s*)?let manager = Unmanaged<DiscordManager>\.fromOpaque\(userData!\)\s*\.takeUnretainedValue\(\)\s*(?:print\([^\n]*\)\s*)?Discord_Client_Connect\(manager\.getClient\(\)\)\s*\},\s*nil,\s*(Unmanaged\.passRetained\((?:self|manager)\)\.toOpaque\(\))'
source, count = re.subn(pattern, r'Self.tokenUpdateCallback,\n\t\t\t\t\tSelf.releaseManager,\n\t\t\t\t\t\1', source)
if count != 3:
    raise SystemExit(f"Unexpected Discord token update callback count: {count}")
replace("Discord_Client_Authorize(client, &args, self.authCallback, nil, userDataPtr)", "Discord_Client_Authorize(client, &args, self.authCallback, Self.releaseManager, userDataPtr)")
replace("\t\t\ttokenCallback,\n\t\t\tnil,\n\t\t\tUnmanaged.passRetained(self).toOpaque()", "\t\t\ttokenCallback,\n\t\t\tSelf.releaseManager,\n\t\t\tUnmanaged.passRetained(self).toOpaque()")
replace("\t\t\ttokenCallback,\n\t\t\tnil,\n\t\t\tUnmanaged.passRetained(manager).toOpaque()", "\t\t\ttokenCallback,\n\t\t\tSelf.releaseManager,\n\t\t\tUnmanaged.passRetained(manager).toOpaque()")
replace("\t\t\tprint(\"⚠️ No valid refresh token available\")\n\t\t\treturn", """\t\t\trequiresReauthorization = true
\t\t\thandleError(\"Discord session expired. Connect the account again.\")
\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": true])
\t\t\treturn""")
# Bound rejected-reference caches for long sessions.
replace("\t\t\t\tif (recovery == .large || recovery == .both), let value = sentLarge", "\t\t\t\tif rejectedLargeImages.count >= 256 { rejectedLargeImages.removeFirst() }\n\t\t\t\tif rejectedSmallImages.count >= 256 { rejectedSmallImages.removeFirst() }\n\t\t\t\tif (recovery == .large || recovery == .both), let value = sentLarge")

source = source.replace("Self.tokenUpdateCallback", "DiscordManager.tokenUpdateCallback")
source = source.replace("Self.releaseManager", "DiscordManager.releaseManager")


# Optional name is submitted via the SDK; this older SDK may replace it.
replace("\tprivate var configuredLargeImage = \"\"", "\tprivate var configuredApplicationName = \"\"\n\tprivate var configuredLargeImage = \"\"")
replace("\tpublic func setImageConfiguration(large: String", """\tpublic func setApplicationDisplayName(_ name: String) {
\t\tlet value = IRPCPresencePolicy.activityText(name, maximumBytes: 128)
\t\tguard value != configuredApplicationName else { return }
\t\tconfiguredApplicationName = value
\t\tblockedAfterFailure = false
\t\tlastTitle = \"\"
\t}

\tpublic func setImageConfiguration(large: String""")
replace('let displayName = IRPCPresencePolicy.activityText(presentationHeaderSong ? title : artist, minimumBytes: 2)', 'let displayName = IRPCPresencePolicy.activityText(configuredApplicationName.isEmpty ? (presentationHeaderSong ? title : artist) : configuredApplicationName, minimumBytes: 2)')


# Additional user-selected activity fields and a configurable, bounded send interval.
replace("\tprivate var configuredApplicationName = \"\"", """\tprivate var showTitle = true
\tprivate var showArtist = true
\tprivate var showAlbum = false
\tprivate var albumName = \"\"
\tprivate var customActivityText = \"\"
\tprivate var customLargeText = \"\"
\tprivate var customSmallText = \"\"
\tprivate var presentationListening = false
\tprivate var listeningUnsupported = false
\tprivate var configuredInterval: TimeInterval = 4
\tprivate var configuredApplicationName = \"\"""")
replace("\tpublic func setApplicationDisplayName(_ name: String) {", """\tpublic func setPresenceExtras(showTitle: Bool, showArtist: Bool, showAlbum: Bool, album: String,
\t\tactivityText: String, largeText: String, smallText: String, listening: Bool, interval: Double) {
\t\tlet safeInterval = interval.isFinite ? min(60, max(4, interval)) : 4
\t\tlet album = IRPCPresencePolicy.activityText(album)
\t\tlet activityText = IRPCPresencePolicy.activityText(activityText)
\t\tlet largeText = IRPCPresencePolicy.activityText(largeText)
\t\tlet smallText = IRPCPresencePolicy.activityText(smallText)
\t\tguard showTitle != self.showTitle || showArtist != self.showArtist || showAlbum != self.showAlbum ||
\t\t\talbum != albumName || activityText != customActivityText || largeText != customLargeText ||
\t\t\tsmallText != customSmallText || listening != presentationListening || safeInterval != configuredInterval else { return }
\t\tif listening != presentationListening { listeningUnsupported = false }
\t\tself.showTitle = showTitle
\t\tself.showArtist = showArtist
\t\tself.showAlbum = showAlbum
\t\talbumName = album
\t\tcustomActivityText = activityText
\t\tcustomLargeText = largeText
\t\tcustomSmallText = smallText
\t\tpresentationListening = listening
\t\tconfiguredInterval = safeInterval
\t\tblockedAfterFailure = false
\t\tlastTitle = \"\"
\t}

\tpublic func setApplicationDisplayName(_ name: String) {""")
replace("previousPosition: lastCurrentTime, position: position, paused: presentationPaused)", "previousPosition: lastCurrentTime, position: position, paused: presentationPaused, minimumInterval: configuredInterval)")
replace("let delay = max(0.05, 4 - max(0, now - lastSentAt))", "let delay = max(0.05, configuredInterval - max(0, now - lastSentAt))")
replace("let delay = max(0, 4 - (ProcessInfo.processInfo.systemUptime - lastSentAt))", "let delay = max(0, configuredInterval - (ProcessInfo.processInfo.systemUptime - lastSentAt))")
replace("\t\tDiscord_Activity_SetType(&activity, diagnosticListening ? Discord_ActivityTypes_Listening : Discord_ActivityTypes_Playing)", """\t\tlet effectiveListening = diagnosticListening || (!id.hasPrefix(\"irpc-diagnostic-\") && presentationListening && !listeningUnsupported)
\t\tDiscord_Activity_SetType(&activity, effectiveListening ? Discord_ActivityTypes_Listening : Discord_ActivityTypes_Playing)""")
replace("activityType: diagnosticListening ? \"Listening\" : \"Playing\",", "activityType: effectiveListening ? \"Listening\" : \"Playing\",")
replace("\t\tlet safeTitle = IRPCPresencePolicy.activityText(title, minimumBytes: 2)", """\t\tlet detailParts = [customActivityText, showTitle ? title : \"\"].filter { !$0.isEmpty }
\t\tlet safeTitle = IRPCPresencePolicy.activityText(detailParts.isEmpty ? \"Apple Music\" : detailParts.joined(separator: \" · \"), minimumBytes: 2)""")
replace("\t\tlet safeState = IRPCPresencePolicy.activityText(presentationPaused ? \"Paused · \\(artist)\" : artist, minimumBytes: 2)", """\t\tlet stateParts = [showArtist ? artist : \"\", showAlbum ? albumName : \"\"].filter { !$0.isEmpty }
\t\tlet displayState = stateParts.isEmpty ? \"Apple Music\" : stateParts.joined(separator: \" · \")
\t\tlet safeState = IRPCPresencePolicy.activityText(presentationPaused ? IRPCPresencePolicy.pausedState(artist: displayState, position: currentTime, duration: duration, showTime: presentationTimestamps) : displayState, minimumBytes: 2)""")
replace("IRPCPresencePolicy.activityText(\"\\(title) by \\(artist)\", minimumBytes: 2)", "IRPCPresencePolicy.activityText(customLargeText.isEmpty ? \"\\(title) by \\(artist)\" : customLargeText, minimumBytes: 2)")
replace("\t\tlet sentSmall: String?\n", "\t\tlet sentSmall: String?\n\t\tlet smallTextPtr: UnsafeMutablePointer<UInt8>?\n\t\tlet privateAlbum: String\n\t\tlet privateCustomText: String\n")
replace("\t\t\t\t\tcontext.artistPtr?.deallocate()", "\t\t\t\t\tcontext.artistPtr?.deallocate()\n\t\t\t\t\tcontext.smallTextPtr?.deallocate()")
replace("\t\tvar artistPtr: UnsafeMutablePointer<UInt8>?\n", "\t\tvar artistPtr: UnsafeMutablePointer<UInt8>?\n\t\tvar smallTextPtr: UnsafeMutablePointer<UInt8>?\n")
replace("\t\t\tDiscord_ActivityAssets_SetSmallImage(&assets, &small)\n\t\t}", """\t\t\tDiscord_ActivityAssets_SetSmallImage(&assets, &small)
\t\t\tif !customSmallText.isEmpty {
\t\t\t\tvar text = makeDiscordString(from: IRPCPresencePolicy.activityText(customSmallText, minimumBytes: 2))
\t\t\t\tsmallTextPtr = text.ptr
\t\t\t\tDiscord_ActivityAssets_SetSmallText(&assets, &text)
\t\t\t}
\t\t}""")
replace("\t\t\tsentSmall: sentSmall\n", "\t\t\tsentSmall: sentSmall,\n\t\t\tsmallTextPtr: smallTextPtr,\n\t\t\tprivateAlbum: albumName,\n\t\t\tprivateCustomText: customActivityText\n")
replace("\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))", """\t\t\t\tif !context.privateAlbum.isEmpty { description = description.replacingOccurrences(of: context.privateAlbum, with: \"[album]\") }
\t\t\t\tif !context.privateCustomText.isEmpty { description = description.replacingOccurrences(of: context.privateCustomText, with: \"[text]\") }
\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))""")
replace("generation: generation, errorType: type, description: safeDescription, sentLarge: sentLarge, sentSmall: sentSmall)", "generation: generation, errorType: type, description: safeDescription, sentLarge: sentLarge, sentSmall: sentSmall, diagnosticID: diagnosticID)")
replace("generation: Int, errorType: Int, description: String, sentLarge: String?, sentSmall: String?) {", "generation: Int, errorType: Int, description: String, sentLarge: String?, sentSmall: String?, diagnosticID: String) {")
replace("\t\tif !success {\n\t\t\tlet recovery", """\t\tif !success && errorType == 6 && diagnosticID.isEmpty && presentationListening && !listeningUnsupported && description.lowercased().contains(\"activity type\") {
\t\t\tlisteningUnsupported = true
\t\t\tblockedAfterFailure = false
\t\t\tlastTitle = \"\"
\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil, userInfo: [\"event\": \"activityFallback\"])
\t\t\tpublishIfNeeded()
\t\t\treturn
\t\t}
\t\tif !success {
\t\t\tlet recovery""")


# Cache invalidation and tested image-selection/authentication policies.
replace("\tpublic func setImageConfiguration(large: String", """\tpublic func clearRejectedImages() {
\t\trejectedLargeImages.removeAll()
\t\trejectedSmallImages.removeAll()
\t\tblockedAfterFailure = false
\t\tlastTitle = \"\"
\t}

\tpublic func setImageConfiguration(large: String""")
replace("\t\tlet sentLarge = candidates.compactMap { $0 }.first { !rejectedLargeImages.contains($0) }", "\t\tlet sentLarge = IRPCPresencePolicy.imageCandidate(custom: candidates[0], album: candidates[1], fallback: candidates[2], rejected: rejectedLargeImages)")
source = source.replace("manager.requiresReauthorization = !retryable", "manager.requiresReauthorization = IRPCPresencePolicy.requiresReauthorization(retryable: retryable)")
replace("\t\tlet privateCustomText: String\n", "\t\tlet privateCustomText: String\n\t\tlet privateLargeText: String\n\t\tlet privateSmallText: String\n\t\tlet privateName: String\n")
replace("\t\t\tprivateCustomText: customActivityText\n", "\t\t\tprivateCustomText: customActivityText,\n\t\t\tprivateLargeText: customLargeText,\n\t\t\tprivateSmallText: customSmallText,\n\t\t\tprivateName: configuredApplicationName\n")
replace("\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))", """\t\t\t\tif !context.privateLargeText.isEmpty { description = description.replacingOccurrences(of: context.privateLargeText, with: \"[text]\") }
\t\t\t\tif !context.privateSmallText.isEmpty { description = description.replacingOccurrences(of: context.privateSmallText, with: \"[text]\") }
\t\t\t\tif !context.privateName.isEmpty { description = description.replacingOccurrences(of: context.privateName, with: \"[name]\") }
\t\t\t\tdescription = IRPCRedaction.sanitize(String(description.prefix(2000)))""")


# Diagnostics report selected sources without exposing private URLs or keys.
replace("\t\tlet sentSmall = smallCandidate.flatMap { rejectedSmallImages.contains($0) ? nil : $0 }", """\t\tlet sentSmall = smallCandidate.flatMap { rejectedSmallImages.contains($0) ? nil : $0 }
\t\tlet source: String
\t\tif sentLarge == nil { source = \"Text only\" }
\t\telse if sentLarge == candidates[0] { source = \"Custom image\" }
\t\telse if sentLarge == candidates[1] { source = \"Current resolved artwork\" }
\t\telse { source = \"Configured fallback\" }
\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\tuserInfo: [\"event\": \"assetSelection\", \"source\": source, \"small\": sentSmall != nil])""")


# Authentication retries also honor an SDK-provided 429 retry-after.
replace("\tprivate func scheduleReconnect() {", "\tprivate func scheduleReconnect(minimumDelay: TimeInterval = 0) {")
replace("IRPCPresencePolicy.retryDelay(attempt: reconnectAttempt, retryAfter: 0, jitter: Double.random(in: 0...1))", "IRPCPresencePolicy.retryDelay(attempt: reconnectAttempt, retryAfter: minimumDelay, jitter: Double.random(in: 0...1))")
for suffix in ("\n\t\tguard success else {", "\n\t\tTask { @MainActor in"):
    old = "\t\tlet retryable = result.map { Discord_ClientResult_Retryable($0) } ?? true" + suffix
    new = "\t\tlet status = result.map { Int(Discord_ClientResult_Status($0).rawValue) } ?? 0\n\t\tlet retryAfter = result.map { Double(Discord_ClientResult_RetryAfter($0)) } ?? 0\n\t\tlet retryable = (result.map { Discord_ClientResult_Retryable($0) } ?? true) || status == 429" + suffix
    replace(old, new)
old = "if retryable { DispatchQueue.main.async { manager.scheduleReconnect() } }"
if source.count(old) != 2:
    raise SystemExit("Unexpected authentication reconnect count")
source = source.replace(old, "if retryable { DispatchQueue.main.async { manager.scheduleReconnect(minimumDelay: retryAfter) } }")


# Retain a server-imposed reconnect deadline even if another timer exists.
replace("\tprivate var reconnectAttempt = 0", "\tprivate var reconnectNotBefore: TimeInterval = 0\n\tprivate var reconnectAttempt = 0")
replace("\tprivate func scheduleReconnect(minimumDelay: TimeInterval = 0) {\n\t\tguard !isShutDown", """\tprivate func scheduleReconnect(minimumDelay: TimeInterval = 0) {
\t\tif minimumDelay.isFinite && minimumDelay > 0 {
\t\t\treconnectNotBefore = max(reconnectNotBefore, ProcessInfo.processInfo.systemUptime + minimumDelay)
\t\t}
\t\tguard !isShutDown""")
replace("\t\tlet delay = IRPCPresencePolicy.retryDelay(attempt: reconnectAttempt, retryAfter: minimumDelay, jitter: Double.random(in: 0...1))", "\t\tlet delay = IRPCPresencePolicy.retryDelay(attempt: reconnectAttempt, retryAfter: max(0, reconnectNotBefore - ProcessInfo.processInfo.systemUptime), jitter: Double.random(in: 0...1))")
replace("\t\t\tguard !self.isReady && !self.isAuthorizing && !self.sdkReconnectInProgress else { return }\n\t\t\tTask", """\t\t\tguard !self.isReady && !self.isAuthorizing && !self.sdkReconnectInProgress else { return }
\t\t\tif ProcessInfo.processInfo.systemUptime < self.reconnectNotBefore { self.scheduleReconnect(); return }
\t\t\tTask""")
replace("\t\t\t\tmanager.reconnectAttempt = 0\n", "\t\t\t\tmanager.reconnectAttempt = 0\n\t\t\t\tmanager.reconnectNotBefore = 0\n")
replace("\t\t\t\tprint(\"⚠️ No existing token found or token invalid\")\n\t\t\t\treturn", """\t\t\t\trequiresReauthorization = true
\t\t\t\thandleError(\"Discord session is missing or expired. Connect the account again.\")
\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": true])
\t\t\t\treturn""")
replace("\t\t\tprint(\"❌ Failed to parse token data from Discord\")", """\t\t\tTask { @MainActor in
\t\t\t\tguard !manager.isShutDown else { return }
\t\t\t\tmanager.requiresReauthorization = true
\t\t\t\tmanager.handleError(\"Discord session refresh returned no usable token. Connect the account again.\")
\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": true])
\t\t\t}""")


# Do not leave the UI indefinitely authorizing if the code exchange fails.
replace("""\t\tlet tokenCallback: Discord_Client_TokenExchangeCallback = {
\t\t\tresult, token, refreshToken, tokenType, expiresIn, scope, userData in
\t\t\tlet manager = Unmanaged<DiscordManager>.fromOpaque(userData!).takeUnretainedValue()

\t\t\tif let tokenPtr""", """\t\tlet tokenCallback: Discord_Client_TokenExchangeCallback = {
\t\t\tresult, token, refreshToken, tokenType, expiresIn, scope, userData in
\t\t\tlet manager = Unmanaged<DiscordManager>.fromOpaque(userData!).takeUnretainedValue()
\t\t\tguard let result = result, Discord_ClientResult_Successful(result) else {
\t\t\t\tTask { @MainActor in
\t\t\t\t\tguard !manager.isShutDown else { return }
\t\t\t\t\tmanager.requiresReauthorization = true
\t\t\t\t\tmanager.handleError(\"Discord authorization could not be completed. Check the application configuration and try again.\")
\t\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": true])
\t\t\t\t}
\t\t\t\treturn
\t\t\t}

\t\t\tif let tokenPtr""")
start = find_required("\t\t// Token exchange callback")
end = find_required("\n\t\tDiscord_Client_GetToken(", start)
section = source[start:end].rstrip("\n")
old = "\t\t\t}\n\t\t}"
if not section.endswith(old):
    raise SystemExit("Unexpected authorization token callback ending")
section = section[:-len(old)] + """\t\t\t} else {
\t\t\t\tTask { @MainActor in
\t\t\t\t\tguard !manager.isShutDown else { return }
\t\t\t\t\tmanager.requiresReauthorization = true
\t\t\t\t\tmanager.handleError(\"Discord returned no usable authorization token. Try connecting again.\")
\t\t\t\t\tNotificationCenter.default.post(name: Notification.Name(\"IRPCSDKEvent\"), object: nil,
\t\t\t\t\t\tuserInfo: [\"event\": \"authRecovery\", \"required\": true])
\t\t\t\t}
\t\t\t}
\t\t}"""
source = source[:start] + section + source[end:]


# SDK log lines are not guaranteed to scrub credentials. Preserve severity and
# a few fixed diagnostics; native request results still carry redacted details.
replace("\t\t\t\t\tlet safe = IRPCRedaction.sanitize(String(messageStr.prefix(1000)))", """\t\t\t\t\tlet lower = messageStr.lowercased()
\t\t\t\t\tlet safe = lower.contains(\"client not ready\") ? \"Client not ready\" :
\t\t\t\t\t\t(lower.contains(\"rate limit\") ? \"SDK rate limit reported\" : \"SDK warning or error; details withheld to protect credentials\")""")
replace("\tpublic func hasStoredToken() -> Bool { loadExistingToken() != nil }", """\tprivate func redactStoredCredentials(_ value: String) -> String {
\t\tvar result = value
\t\tif let token = loadExistingToken() {
\t\t\tfor secret in [token.accessToken, token.refreshToken].compactMap({ $0 }) where !secret.isEmpty {
\t\t\t\tresult = result.replacingOccurrences(of: secret, with: \"[redacted]\")
\t\t\t}
\t\t}
\t\treturn IRPCRedaction.sanitize(result)
\t}

\tpublic func hasStoredToken() -> Bool { loadExistingToken() != nil }""")
replace("\t\t\t\t\tguard !manager.isShutDown else { return }\n\t\t\t\t\tNotificationCenter.default.post", "\t\t\t\t\tguard !manager.isShutDown else { return }\n\t\t\t\t\tlet sanitizedDescription = success ? safeDescription : manager.redactStoredCredentials(safeDescription)\n\t\t\t\t\tNotificationCenter.default.post")
replace('"description": safeDescription,', '"description": sanitizedDescription,')
replace('errorType: type, description: safeDescription, sentLarge:', 'errorType: type, description: sanitizedDescription, sentLarge:')


replace('if !success && errorType == 6 && diagnosticID.isEmpty && presentationListening && !listeningUnsupported && description.lowercased().contains("activity type") {', 'if !success && IRPCPresencePolicy.shouldFallbackListening(errorType: errorType, description: description, requested: presentationListening, diagnostic: !diagnosticID.isEmpty, alreadyFallback: listeningUnsupported) {')


# Authentication result strings are SDK-owned allocations; redact before UI.
replace("\t\t\tDiscord_ClientResult_Error(result, &errorStr)\n\t\t\tif let errorPtr", "\t\t\tDiscord_ClientResult_Error(result, &errorStr)\n\t\t\tdefer { if let ptr = errorStr.ptr { Discord_Free(ptr) } }\n\t\t\tif let errorPtr")
replace('manager.handleError("Authentication Error: \\(messageStr)")', 'manager.handleError("Authentication Error: \\(IRPCRedaction.sanitize(messageStr))")')

path.chmod(path.stat().st_mode | stat.S_IWUSR)
path.write_text(marker + patch_hash + "\n" + source)
