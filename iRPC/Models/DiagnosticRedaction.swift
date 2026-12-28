import Foundation

// Applied before native diagnostics leave the SDK wrapper and again on export.
enum IRPCRedaction {
    static func sanitize(_ value: String) -> String {
        var text = value
        let patterns = [
            #"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]+"#,
            #"(?i)[\"']?(?:access[_-]?token|refresh[_-]?token|authorization|client[_-]?secret|password|api[_-]?key|code|cookie)[\"']?\s*[:=]\s*(?:\"[^\"]*\"|'[^']*'|[^\s,;}]+)"#,
            #"(?i)https?://[^\s\"'<>]+"#,
            #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#,
            #"\b\d{16,22}\b"#,
            #"\b[A-Za-z0-9_-]{24,}\.[A-Za-z0-9_-]{6,}\.[A-Za-z0-9_-]{20,}\b"#,
            #"\bmfa\.[A-Za-z0-9_-]{20,}\b"#,
            #"\b[A-Za-z0-9_~+/=-]{40,}\b"#
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: "[redacted]", options: .regularExpression)
        }
        return text
    }
}
