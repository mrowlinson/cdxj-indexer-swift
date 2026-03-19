import Foundation

/// Simple multipart/form-data parser.
/// Parses boundary-separated parts and extracts name/value pairs.
public struct MultipartParser {
    public struct Part {
        public let name: String
        public let value: String
    }

    /// Parse multipart form data.
    /// - Parameters:
    ///   - data: The form data bytes
    ///   - boundary: The multipart boundary string
    /// - Returns: Array of name/value parts
    public static func parse(data: Data, boundary: String) throws -> [Part] {
        guard let str = String(data: data, encoding: .utf8) else {
            throw MultipartError.invalidEncoding
        }

        let delimiter = "--" + boundary
        let sections = str.components(separatedBy: delimiter)
        var parts: [Part] = []

        for section in sections {
            let trimmed = section.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "--" { continue }

            // Parse headers and body separated by blank line
            let headerBodySep = "\r\n\r\n"
            guard let sepRange = section.range(of: headerBodySep) else {
                // Try \n\n
                guard let sepRange2 = section.range(of: "\n\n") else { continue }
                let headers = String(section[section.startIndex..<sepRange2.lowerBound])
                let body = String(section[sepRange2.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let name = extractName(from: headers) {
                    parts.append(Part(name: name, value: body))
                }
                continue
            }

            let headers = String(section[section.startIndex..<sepRange.lowerBound])
            let body = String(section[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

            if let name = extractName(from: headers) {
                parts.append(Part(name: name, value: body))
            }
        }

        return parts
    }

    private static func extractName(from headers: String) -> String? {
        // Look for Content-Disposition: form-data; name="fieldname"
        for line in headers.components(separatedBy: "\r\n") + headers.components(separatedBy: "\n") {
            if line.lowercased().contains("content-disposition") {
                if let nameRange = line.range(of: "name=\"") {
                    let afterName = line[nameRange.upperBound...]
                    if let endQuote = afterName.firstIndex(of: "\"") {
                        return String(afterName[afterName.startIndex..<endQuote])
                    }
                }
                // Try without quotes
                if let nameRange = line.range(of: "name=") {
                    let afterName = line[nameRange.upperBound...]
                    let value = afterName.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces)
                    return value
                }
            }
        }
        return nil
    }
}

public enum MultipartError: Error {
    case invalidEncoding
    case missingBoundary
}
