import Foundation

/// Byte-oriented multipart/form-data parser.
/// Splits parts on boundary bytes and headers/body on blank-line bytes;
/// part bodies are kept as raw `Data` (only the framing CRLF/LF before the
/// next boundary is stripped, content whitespace is never trimmed).
public struct MultipartParser {
    public struct Part {
        public let name: String
        public let filename: String?
        public let raw: Data
    }

    /// Parse multipart form data.
    /// - Parameters:
    ///   - data: The form data bytes
    ///   - boundary: The multipart boundary string
    /// - Returns: Array of name/filename/raw parts
    public static func parse(data: Data, boundary: String) throws -> [Part] {
        guard !boundary.isEmpty else { throw MultipartError.missingBoundary }
        let delimiter = Array("--\(boundary)".utf8)
        let sections = splitSections([UInt8](data), delimiter: delimiter)
        var parts: [Part] = []

        // sections[0] is the preamble before the first delimiter.
        for section in sections.dropFirst() {
            // "--" right after a delimiter is the closing terminator.
            if section.starts(with: [0x2D, 0x2D]) { break }

            var content = section[...]
            if content.starts(with: [0x0D, 0x0A]) {
                content = content.dropFirst(2)
            } else if content.first == 0x0A {
                content = content.dropFirst()
            }

            guard let (headerBytes, bodyBytes) = splitHeadersBody(content) else { continue }
            let headerData = Data([UInt8](headerBytes))
            let headers = String(data: headerData, encoding: .utf8)
                ?? String(decoding: headerBytes, as: UTF8.self)
            guard let params = dispositionParams(from: headers) else { continue }
            parts.append(Part(name: params.name, filename: params.filename, raw: Data([UInt8](bodyBytes))))
        }
        return parts
    }

    /// Split on `--boundary`, anchored per RFC 2046 (SHOULD-2): a
    /// delimiter only counts at the start of the data or right after a
    /// LF (which covers both LF and CRLF line endings), so boundary
    /// bytes inside a binary part body cannot split it. Returns slices
    /// (no per-section copies); the preceding line break stays at the
    /// end of the previous section for `splitHeadersBody` to strip.
    /// First-byte + `elementsEqual` scan (SHOULD-1): no per-byte heap
    /// allocation, unlike the old `Array(slice) == needle` comparison.
    private static func splitSections(_ bytes: [UInt8], delimiter: [UInt8]) -> [ArraySlice<UInt8>] {
        var sections: [ArraySlice<UInt8>] = []
        var start = 0
        var i = 0
        while i + delimiter.count <= bytes.count {
            let anchored = i == 0 || bytes[i - 1] == 0x0A
            if anchored, bytes[i] == delimiter[0],
               bytes[i..<(i + delimiter.count)].elementsEqual(delimiter) {
                sections.append(bytes[start..<i])
                i += delimiter.count
                start = i
            } else {
                i += 1
            }
        }
        sections.append(bytes[start..<bytes.count])
        return sections
    }

    private static func range(of needle: [UInt8], in haystack: ArraySlice<UInt8>) -> Range<Int>? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        let lastStart = haystack.endIndex - needle.count
        var i = haystack.startIndex
        while i <= lastStart {
            if haystack[i] == needle[0],
               haystack[i..<(i + needle.count)].elementsEqual(needle) {
                return i..<(i + needle.count)
            }
            i += 1
        }
        return nil
    }

    /// Split a section into header bytes and raw body bytes on the first
    /// blank line (`\r\n\r\n`, falling back to `\n\n`). Strips exactly one
    /// framing line break (CRLF or LF) from the end of the body.
    private static func splitHeadersBody(_ section: ArraySlice<UInt8>)
        -> (headers: ArraySlice<UInt8>, body: ArraySlice<UInt8>)? {
        let separator: Range<Int>?
        if let crlf = range(of: [0x0D, 0x0A, 0x0D, 0x0A], in: section) {
            separator = crlf
        } else {
            separator = range(of: [0x0A, 0x0A], in: section)
        }
        guard let sep = separator else { return nil }
        var body = section[sep.upperBound...]
        if body.count >= 2, body[body.index(body.endIndex, offsetBy: -2)] == 0x0D,
           body[body.index(before: body.endIndex)] == 0x0A {
            body = body.dropLast(2)
        } else if body.last == 0x0A {
            body = body.dropLast()
        }
        return (section[section.startIndex..<sep.lowerBound], body)
    }

    /// Parse `Content-Disposition` parameters by key, so `filename="..."`
    /// can never be mistaken for `name="..."` (substring trap).
    private static func dispositionParams(from headers: String)
        -> (name: String, filename: String?)?
    {
        for rawLine in headers.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine)
            if line.hasSuffix("\r") { line.removeLast() }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("content-disposition") else { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { return nil }
            let rest = trimmed[trimmed.index(after: colon)...]
            var name: String?
            var filename: String?
            for token in splitRespectingQuotes(rest).dropFirst() {
                guard let eq = token.firstIndex(of: "=") else { continue }
                let key = token[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
                let value = unquote(String(token[token.index(after: eq)...]))
                if key == "name" {
                    name = value
                } else if key == "filename" {
                    filename = value
                }
            }
            if let name { return (name, filename) }
            return nil
        }
        return nil
    }

    private static func splitRespectingQuotes(_ string: Substring) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false
        for ch in string {
            if escaped {
                current.append(ch)
                escaped = false
            } else if inQuotes && ch == "\\" {
                current.append(ch)
                escaped = true
            } else if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch == ";" && !inQuotes {
                tokens.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        tokens.append(current)
        return tokens
    }

    // Note (SHOULD-8): this unescapes any `\x` to `x`. Python
    // `cgi.parse_header` only handles `\\` and `\"`, but upstream
    // postquery.py uses the `multipart` package, whose unquoting was
    // UNVERIFIED at fix time (package unavailable, no installs/network).
    // Kept as-is and documented rather than narrowed on a guess.
    private static func unquote(_ string: String) -> String {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else {
            return trimmed
        }
        let inner = trimmed.dropFirst().dropLast()
        var result = ""
        var escaped = false
        for ch in inner {
            if escaped {
                result.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                result.append(ch)
            }
        }
        return result
    }
}

public enum MultipartError: Error {
    // `invalidEncoding` removed (SHOULD-9): grep-verified never thrown
    // anywhere. Header parsing falls back to lossy UTF-8 decoding.
    case missingBoundary
}
