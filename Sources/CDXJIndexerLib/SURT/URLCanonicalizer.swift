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
        // MUST-1 (opus review, decision 4 reversed): `components.query`
        // percent-decodes and is nil when the decoded bytes are not valid
        // UTF-8 (e.g. a multipart file part encoded as %9C), which used to
        // drop the whole query (incl. __wb_method=post) from the SURT key.
        // Fall back to the still-encoded query so SURT's lowercase+sort
        // keeps it. Minimal fix chosen over byte-level Python-surt
        // canonicalization: the decoded path is untouched whenever it
        // succeeds, so every previously-passing key is byte-identical.
        // Python-surt golden UNVERIFIED (surt package unavailable, no
        // installs/network permitted) — structural golden in tests.
        let query = components.query
            ?? components.percentEncodedQuery
            ?? Self.rawQuery(in: urlString)

        return CanonicalURL(
            scheme: scheme,
            host: host,
            port: port,
            path: path,
            query: query,
            fragment: components.fragment
        )
    }

    /// Last-resort raw query extraction: substring after the first `?`,
    /// up to the first `#`. Used only when both decoded and
    /// percent-encoded URLComponents queries are nil.
    private static func rawQuery(in urlString: String) -> String? {
        // Only a `?` before any `#` starts a query (a `?` inside the
        // fragment must not become one).
        let fragmentStart = urlString.firstIndex(of: "#") ?? urlString.endIndex
        let beforeFragment = urlString[..<fragmentStart]
        guard let question = beforeFragment.firstIndex(of: "?") else { return nil }
        return String(beforeFragment[beforeFragment.index(after: question)...])
    }
}
