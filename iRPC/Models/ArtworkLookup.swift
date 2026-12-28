import Foundation
import MusicKit

actor ArtworkLookup {
    static let shared = ArtworkLookup()
    private struct Entry {
        let url: URL?
        let expires: Date
    }
    private struct Response: Decodable {
        let results: [Track]
    }
    private struct Track: Decodable {
        let trackName: String?
        let artistName: String?
        let artworkUrl100: String?
    }
    private var cache: [String: Entry] = [:]
    private var pending: [String: Task<URL?, Never>] = [:]
    private var cacheGeneration = 0
    private var validationCache: [URL: Entry] = [:]
    private var artistCache: [String: Entry] = [:]
    private struct ArtistResult { let url: URL?; let failed: Bool }
    private var pendingArtists: [String: Task<ArtistResult, Never>] = [:]
    private var artistBackoffUntil: Date?

    func url(title: String, artist: String) async -> URL? {
        let key = Self.normalized(title) + "|" + Self.normalized(artist)
        if let entry = cache[key], entry.expires > Date() { return entry.url }
        if let task = pending[key] { return await task.value }
        let generation = cacheGeneration
        let task = Task { await Self.search(title: title, artist: artist) }
        pending[key] = task
        let result = await task.value
        guard generation == cacheGeneration else { return result }
        pending[key] = nil
        if cache.count >= 500, let oldest = cache.min(by: { $0.value.expires < $1.value.expires })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = Entry(url: result, expires: Date().addingTimeInterval(result == nil ? 120 : 86400))
        return result
    }

    func clear() {
        cacheGeneration += 1
        cache.removeAll()
        validationCache.removeAll()
        artistCache.removeAll()
        artistBackoffUntil = nil
        for task in pendingArtists.values { task.cancel() }
        pendingArtists.removeAll()
        for task in pending.values { task.cancel() }
        pending.removeAll()
    }

    func artistURL(name: String) async -> URL? {
        let key = Self.normalized(name)
        guard !key.isEmpty else { return nil }
        if let entry = artistCache[key], entry.expires > Date() { return entry.url }
        if let task = pendingArtists[key] { return await task.value.url }
        if let until = artistBackoffUntil, until > Date() { return nil }
        guard MusicAuthorization.currentStatus == .authorized else { return nil }
        let generation = cacheGeneration
        let task = Task { await Self.searchArtist(name: name) }
        pendingArtists[key] = task
        let result = await task.value
        guard generation == cacheGeneration else { return nil }
        pendingArtists[key] = nil
        if result.failed { artistBackoffUntil = Date().addingTimeInterval(900) }
        if artistCache.count >= 200, let oldest = artistCache.min(by: { $0.value.expires < $1.value.expires })?.key {
            artistCache.removeValue(forKey: oldest)
        }
        artistCache[key] = Entry(url: result.url, expires: Date().addingTimeInterval(result.url == nil ? 900 : 86400))
        return result.url
    }

    private static func searchArtist(name: String) async -> ArtistResult {
        do {
            var request = MusicCatalogSearchRequest(term: name, types: [Artist.self])
            request.includeTopResults = true
            let response = try await request.response()
            for result in response.topResults {
                if case .artist = result, normalized(result.title) == normalized(name) {
                    return ArtistResult(url: result.artwork?.url(width: 300, height: 300), failed: false)
                }
            }
        } catch {
            let nsError = error as NSError
            let description = IRPCRedaction.sanitize(nsError.localizedDescription.replacingOccurrences(of: name, with: "[artist]"))
            let category = IRPCRedaction.sanitize(String(String(reflecting: error).prefix(300)).replacingOccurrences(of: name, with: "[artist]"))
            let message = "Artist artwork search failed (\(nsError.domain), code \(nsError.code), \(category)): \(description)"
            await MainActor.run {
                Diagnostics.shared.musicKitIssue = "Artist catalog request failed. Check MusicKit App Service, signing, Apple Music authorization and account."
                Diagnostics.shared.log(.warning, message)
            }
            return ArtistResult(url: nil, failed: true)
        }
        return ArtistResult(url: nil, failed: false)
    }

    func validatedArtistURL(name: String) async -> URL? {
        guard let candidate = await artistURL(name: name), await isUsable(candidate) else { return nil }
        return candidate
    }

    // Resolve without blocking presence; only publish remotely accessible HTTPS images.
    func resolvedArtwork(native: URL?, title: String, artist: String) async -> (url: URL?, source: String) {
        if let native = native, await isUsable(native) { return (native, "Current album") }
        if let catalog = await url(title: title, artist: artist), await isUsable(catalog) { return (catalog, "Apple Music catalog") }
        if let artistImage = await validatedArtistURL(name: artist) { return (artistImage, "Artist artwork") }
        return (nil, "Configured fallback or text only")
    }

    private func isUsable(_ url: URL) async -> Bool {
        guard url.scheme?.lowercased() == "https", url.absoluteString.utf8.count <= 256 else { return false }
        if let cached = validationCache[url], cached.expires > Date() { return cached.url != nil }
        let generation = cacheGeneration
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        let started = ProcessInfo.processInfo.systemUptime
        var valid = false
        var status: Int?
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            status = (response as? HTTPURLResponse)?.statusCode
            if status == 403 || status == 405 {
                request.httpMethod = "GET"
                request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
                let (stream, getResponse) = try await URLSession.shared.bytes(for: request)
                for try await _ in stream { break }
                status = (getResponse as? HTTPURLResponse)?.statusCode
                valid = status.map { (200...299).contains($0) } ?? false
                if let mime = getResponse.mimeType { valid = valid && mime.lowercased().hasPrefix("image/") }
            } else {
                valid = status.map { (200...299).contains($0) } ?? false
                if let mime = response.mimeType { valid = valid && mime.lowercased().hasPrefix("image/") }
            }
        } catch { valid = false }
        let latency = ProcessInfo.processInfo.systemUptime - started
        let responseStatus = status
        let responseValid = valid
        if !Task.isCancelled { await MainActor.run { Diagnostics.shared.recordArtwork(status: responseStatus, latency: latency, success: responseValid) } }
        if generation == cacheGeneration && !Task.isCancelled {
            if validationCache.count >= 500, let oldest = validationCache.min(by: { $0.value.expires < $1.value.expires })?.key {
                validationCache.removeValue(forKey: oldest)
            }
            validationCache[url] = Entry(url: valid ? url : nil, expires: Date().addingTimeInterval(valid ? 86400 : 120))
        }
        return valid
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func search(title: String, artist: String) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: title + " " + artist),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        guard let url = components.url else { return nil }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            await MainActor.run { Diagnostics.shared.recordArtwork(status: status, latency: elapsed) }
            guard status == 200 else { return nil }
            let tracks = try JSONDecoder().decode(Response.self, from: data).results
            let match = tracks.first {
                normalized($0.trackName ?? "") == normalized(title) &&
                normalized($0.artistName ?? "") == normalized(artist)
            }
            guard let artwork = match?.artworkUrl100 else { return nil }
            return URL(string: artwork.replacingOccurrences(of: "100x100", with: "600x600"))
        } catch {
            if !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                await MainActor.run { Diagnostics.shared.recordArtwork(status: nil, latency: elapsed) }
            }
            return nil
        }
    }
}
