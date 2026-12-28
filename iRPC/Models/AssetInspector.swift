import Foundation
import Combine
import ImageIO

@MainActor
final class AssetInspector: ObservableObject {
    @Published var source = "No artwork"
    @Published var displayURL = "Unavailable"
    @Published var status = "Not inspected"
    @Published var response = "Unavailable"
    @Published var cache = "Unknown"
    @Published var dimensions = "Unavailable"
    @Published var failure = "None"

    private enum InspectionError: LocalizedError {
        case tooLarge
        var errorDescription: String? { "Image exceeds the 10 MB inspection limit" }
    }
    nonisolated private static let maximumBytes = 10_000_000
    private var revision = 0

    // Stream with a hard cap; do not retain an unbounded response in memory.
    nonisolated private static func download(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if response.expectedContentLength > Int64(maximumBytes) { throw InspectionError.tooLarge }
        var data = Data()
        data.reserveCapacity(min(maximumBytes, max(0, Int(response.expectedContentLength))))
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw InspectionError.tooLarge }
            data.append(byte)
        }
        return (data, response)
    }

    func prepare(_ url: URL?) {
        revision += 1
        source = url == nil ? "No artwork" : (url?.scheme?.lowercased() == "https" ? "External image" : "Local or unsupported URL")
        var components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        components?.query = nil
        components?.fragment = nil
        displayURL = components?.string ?? "Unavailable"
        status = url == nil ? "No artwork URL" : "Not inspected"
        response = "Unavailable"
        dimensions = "Unavailable"
        failure = "None"
        cache = url.map { URLCache.shared.cachedResponse(for: URLRequest(url: $0)) == nil ? "No cached response" : "Cached response available" } ?? "Unknown"
    }

    func inspect(_ url: URL?) async -> Bool {
        prepare(url)
        guard let url = url else { failure = "No artwork URL"; return false }
        let currentRevision = revision
        status = "Loading"
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        do {
            let (data, result) = try await Self.download(request)
            guard revision == currentRevision else { return false }
            if let http = result as? HTTPURLResponse {
                response = "HTTP \(http.statusCode)"
                guard (200...299).contains(http.statusCode) else { status = "Failed"; failure = response; return false }
            } else { response = "Non-HTTP response" }
            guard data.count <= 10_000_000,
                  let image = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth], let height = properties[kCGImagePropertyPixelHeight] else {
                status = "Failed"; failure = "Image is too large or could not be decoded"; return false
            }
            dimensions = "\(width) × \(height)"
            status = "Loaded and decoded"
            return true
        } catch {
            guard revision == currentRevision else { return false }
            status = "Failed"
            failure = IRPCRedaction.sanitize(error.localizedDescription)
            return false
        }
    }
}
