#!/usr/bin/env python3
"""Apply a small, deterministic patch to the pinned DiscordSocialKit checkout."""
from pathlib import Path
import sys
import stat

path = Path(sys.argv[1])
source = path.read_text()

def replace(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit(f"Unexpected DiscordSocialKit source: {old[:90]!r}")
    source = source.replace(old, new, 1)

replace("private let presenceUpdateInterval: TimeInterval = 15", """private let presenceUpdateInterval: TimeInterval = 15
	private var lastSentAt: TimeInterval = 0
	private let minimumSendInterval: TimeInterval = 4
	private let refreshInterval: TimeInterval = 30""")

replace("Discord_Activity_SetType(&activity, Discord_ActivityTypes_Playing)", "Discord_Activity_SetType(&activity, Discord_ActivityTypes_Listening)")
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
path.chmod(path.stat().st_mode | stat.S_IWUSR)
path.write_text(source)
