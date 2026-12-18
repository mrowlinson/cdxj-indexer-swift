import Foundation

/// Sort-friendly URI Reordering Transform.
/// Converts URLs to a canonical sorted form:
///   http://example.com/path?query → com,example)/path?query
public struct SURT {
    /// Convert a URL string to SURT form.
    public static func surt(_ urlString: String) -> String {
        guard let canonical = URLCanonicalizer.canonicalize(urlString) else {
            return urlString
        }

        // Reverse host components and join with commas
        let hostParts = canonical.host.split(separator: ".").reversed()
        let reversedHost = hostParts.joined(separator: ",")

        // Add port if non-default
        var surtHost = reversedHost
        if let port = canonical.port {
            let isDefault = (canonical.scheme == "http" && port == 80) ||
                            (canonical.scheme == "https" && port == 443)
            if !isDefault {
                surtHost += ":\(port)"
            }
        }

        // Build the SURT key — lowercase first, then sort query params.
        // `canonical.query` falls back to the percent-encoded query when
        // decoding would be invalid UTF-8 (see URLCanonicalizer), so a
        // query like post_0=%9C is kept (lowercased to %9c) instead of
        // dropping __wb_method=post and collapsing onto the bare GET key.
        var result = surtHost + ")" + canonical.path
        if let query = canonical.query, !query.isEmpty {
            // Sort query parameters for canonical form (matching Python surt library)
            let lowerQuery = query.lowercased()
            let params = lowerQuery.split(separator: "&").sorted()
            result += "?" + params.joined(separator: "&")
        }

        return result.lowercased()
    }
}
