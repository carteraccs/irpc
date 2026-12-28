import Foundation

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
        for task in pending.values { task.cancel() }
        pending.removeAll()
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
