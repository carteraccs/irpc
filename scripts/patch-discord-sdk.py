#!/usr/bin/env python3
"""Apply a small, deterministic patch to the pinned DiscordSocialKit checkout."""
from pathlib import Path
import sys
import stat
import hashlib

path = Path(sys.argv[1])
source = path.read_text()
policy_path = Path(__file__).parent / "PresencePolicy.swift"
patch_hash = hashlib.sha256(Path(__file__).read_bytes() + policy_path.read_bytes()).hexdigest()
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

replace("private let presenceUpdateInterval: TimeInterval = 15", """private let presenceUpdateInterval: TimeInterval = 15
	private var lastSentAt: TimeInterval = 0
	private let minimumSendInterval: TimeInterval = 4
	private let refreshInterval: TimeInterval = 30""")

start = source.index("\t\t// Check cache first")
end = source.index("\n\t\t// Add assets to activity", start)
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
start = source.index("\t\t// Perform an immediate update if we have playback info")
end = source.index("\n\tprivate func handleError", start)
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
start = source.index("\t\t\t\tif let result = result {", source.index("private static let richPresenceCallback"))
end = source.index("\n\t\t\t}", start)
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
start = source.index("\t\t// Convert all times to milliseconds")
end = source.index("\n\t\t// Create context for cleanup", start)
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

path.chmod(path.stat().st_mode | stat.S_IWUSR)
path.write_text(marker + patch_hash + "\n" + source)
