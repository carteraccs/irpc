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

    func url(title: String, artist: String) async -> URL? {
        let key = Self.normalized(title) + "|" + Self.normalized(artist)
        if let entry = cache[key], entry.expires > Date() { return entry.url }
        if let task = pending[key] { return await task.value }
        let task = Task { await Self.search(title: title, artist: artist) }
        pending[key] = task
        let result = await task.value
        pending[key] = nil
        if cache.count >= 500 { cache.removeAll() }
        cache[key] = Entry(url: result, expires: Date().addingTimeInterval(result == nil ? 120 : 86400))
        return result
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
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let tracks = try JSONDecoder().decode(Response.self, from: data).results
            let match = tracks.first {
                normalized($0.trackName ?? "") == normalized(title) &&
                normalized($0.artistName ?? "") == normalized(artist)
            }
            guard let artwork = match?.artworkUrl100 else { return nil }
            return URL(string: artwork.replacingOccurrences(of: "100x100", with: "600x600"))
        } catch {
            return nil
        }
    }
}
