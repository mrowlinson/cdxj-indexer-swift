import Foundation

/// Extracts POST/PUT query data from request records and formats as URL query string.
public struct PostQueryExtractor {
    public static let maxQueryLength = 4096

    /// Build the method+query append string for a request record.
    /// Returns (queryOnly, fullAppendString)
    public static func appendMethodQuery(
        method: String,
        contentType: String?,
        contentLength: String?,
        stream: Data,
        url: String
    ) -> (String, String) {
        var query = ""

        if method == "POST" || method == "PUT" {
            query = queryExtract(mime: contentType, length: contentLength, data: stream, url: url)
        }

        let separator = url.contains("?") ? "&" : "?"
        var appendStr = separator + "__wb_method=" + method
        if !query.isEmpty {
            appendStr += "&" + query
        }

        return (query, appendStr)
    }

    /// Extract query data from POST/PUT body based on content type.
    public static func queryExtract(mime: String?, length: String?, data: Data, url: String) -> String {
        // Parse length
        var maxRead: Int
        if let lengthStr = length, let n = Int(lengthStr) {
            if n == 0 { return "" }
            maxRead = n
        } else if length == nil {
            maxRead = 8192
        } else {
            // Invalid length string
            return ""
        }

        // Read the data (up to maxRead bytes)
        let queryData = data.prefix(maxRead)

        let mime = mime ?? ""

        if mime.hasPrefix("application/x-www-form-urlencoded") {
            // Try to decode as UTF-8
            if let str = String(data: queryData, encoding: .utf8) {
                return urlDecode(str)
            }
            return handleBinary(queryData)
        }

        if mime.hasPrefix("multipart/") {
            // Extract boundary
            if let boundaryRange = mime.range(of: "boundary=") {
                let boundary = String(mime[boundaryRange.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                    .split(separator: ";").first.map(String.init) ?? ""
                if !boundary.isEmpty {
                    do {
                        let parts = try MultipartParser.parse(data: queryData, boundary: boundary)
                        let pairs = parts.map { ($0.name, $0.value) }
                        return urlEncodeForm(pairs)
                    } catch {
                        return handleBinary(queryData)
                    }
                }
            }
            return handleBinary(queryData)
        }

        if mime.hasPrefix("application/json") {
            do {
                let result = try JSONFlattener.flatten(queryData)
                return result
            } catch {
                if !queryData.isEmpty {
                    if let str = String(data: queryData, encoding: .utf8) {
                        FileHandle.standardError.write(Data("Error parsing: \(str)\n".utf8))
                    }
                }
                return ""
            }
        }

        if mime.hasPrefix("text/plain") {
            do {
                return try JSONFlattener.flatten(queryData)
            } catch {
                return handleBinary(queryData)
            }
        }

        if mime.hasPrefix("application/x-amf") {
            // AMF parsing deferred to v2
            FileHandle.standardError.write(Data("Warning: AMF parsing not supported\n".utf8))
            return ""
        }

        return handleBinary(queryData)
    }

    /// Base64 encode binary data as __wb_post_data parameter.
    private static func handleBinary(_ data: Data) -> String {
        let encoded = data.base64EncodedString()
        return "__wb_post_data=" + encoded
    }

    /// URL-decode a form-urlencoded string (+ → space, %XX decoding).
    private static func urlDecode(_ string: String) -> String {
        return string
            .replacingOccurrences(of: "+", with: " ")
            .removingPercentEncoding ?? string
    }

    /// URL-encode key=value pairs for form data.
    private static func urlEncodeForm(_ pairs: [(String, String)]) -> String {
        pairs.map { key, value in
            let k = formEncode(key)
            let v = formEncode(value)
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }

    private static func formEncode(_ string: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    /// Truncate query string to max length.
    public static func truncate(_ query: String) -> String {
        if query.count > maxQueryLength {
            return String(query.prefix(maxQueryLength))
        }
        return query
    }
}
