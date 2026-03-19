import Foundation

/// Canonicalize a URL for SURT transformation:
/// - Lowercase scheme and host
/// - Remove default ports (80 for http, 443 for https)
/// - Normalize path
public struct URLCanonicalizer {
    public struct CanonicalURL {
        public let scheme: String
        public let host: String
        public let port: Int?
        public let path: String
        public let query: String?
        public let fragment: String?

        public var hostWithoutDefaultPort: String {
            if let port = port {
                let isDefault = (scheme == "http" && port == 80) ||
                                (scheme == "https" && port == 443)
                if isDefault { return host }
                return "\(host):\(port)"
            }
            return host
        }
    }

    public static func canonicalize(_ urlString: String) -> CanonicalURL? {
        guard let components = URLComponents(string: urlString) else { return nil }

        let scheme = (components.scheme ?? "http").lowercased()
        var host = (components.host ?? "").lowercased()

        // Remove trailing dot from host
        if host.hasSuffix(".") {
            host = String(host.dropLast())
        }

        let port = components.port
        let path = components.path.isEmpty ? "/" : components.path
        let query = components.query

        return CanonicalURL(
            scheme: scheme,
            host: host,
            port: port,
            path: path,
            query: query,
            fragment: components.fragment
        )
    }
}
