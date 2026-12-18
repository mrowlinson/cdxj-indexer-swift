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
                    // SHOULD-9: `parse` only throws `missingBoundary` on an
                    // empty boundary, already excluded by the guard above,
                    // so the old do/catch was dead. `try?`+guard keeps the
                    // whole-body base64 fallback defensively, with no
                    // dead catch block.
                    guard let parts = try? MultipartParser.parse(data: queryData, boundary: boundary) else {
                        return handleBinary(queryData)
                    }
                    return parts.map { part -> String in
                        let encodedName = formEncode(part.name)
                        let encodedValue: String
                        if let filename = part.filename, !filename.isEmpty {
                            // File part: percent-encode the raw bytes
                            // (upstream fbbf1e8; matches the bytes pywb's
                            // cgi.FieldStorage produces at replay time).
                            encodedValue = percentEncodeBytes(part.raw)
                        } else if String(data: part.raw, encoding: .utf8) != nil {
                            // SHOULD-3: validate UTF-8 via String, then
                            // encode the raw bytes directly. Byte-identical
                            // for valid UTF-8, and avoids BOM/library decode
                            // divergence (Python decode('utf-8') keeps U+FEFF).
                            encodedValue = percentEncodeBytes(part.raw)
                        } else {
                            // OWNER DECISION (b): retain the fbbf1e8
                            // per-part base64 fallback for a non-file
                            // part that is not valid UTF-8, deliberately
                            // diverging from upstream HEAD (03e4307
                            // removed the fallback and raises) so one
                            // malformed part cannot abort indexing.
                            encodedValue = formEncode(handleBinary(part.raw))
                        }
                        return "\(encodedName)=\(encodedValue)"
                    }.joined(separator: "&")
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

    /// Percent-encode raw bytes exactly like Python's
    /// `urllib.parse.quote_plus` on bytes (the `urlencode` quote_via):
    /// unreserved bytes (A-Z a-z 0-9 `-` `_` `.` `~`) pass through,
    /// space (0x20) becomes `+`, every other byte becomes `%XX` uppercase.
    static func percentEncodeBytes(_ data: Data) -> String {
        let hex: [Character] = ["0", "1", "2", "3", "4", "5", "6", "7",
                                "8", "9", "A", "B", "C", "D", "E", "F"]
        var result = ""
        result.reserveCapacity(data.count)
        for byte in data {
            switch byte {
            case 0x20:
                result.append("+")
            case 0x2D, 0x2E, 0x5F, 0x7E, 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
                result.append(Character(UnicodeScalar(byte)))
            default:
                result.append("%")
                result.append(hex[Int(byte >> 4)])
                result.append(hex[Int(byte & 0x0F)])
            }
        }
        return result
    }

    private static func formEncode(_ string: String) -> String {
        percentEncodeBytes(Data(string.utf8))
    }

    /// Truncate query string to max length.
    public static func truncate(_ query: String) -> String {
        if query.count > maxQueryLength {
            return String(query.prefix(maxQueryLength))
        }
        return query
    }
}
