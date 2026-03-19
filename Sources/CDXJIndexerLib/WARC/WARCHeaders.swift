import Foundation

/// Parsed key-value headers from WARC records or HTTP responses/requests.
public struct WARCHeaders {
    /// Ordered key-value pairs (keys lowercased for lookup, originals preserved)
    private var entries: [(key: String, value: String)]
    /// The first line (WARC version line, HTTP status line, or HTTP request line)
    public let statusLine: String?
    /// For HTTP headers: the protocol/method (e.g. "GET", "POST", "HTTP/1.1 200 OK")
    public let protocol_: String?

    public init(entries: [(key: String, value: String)] = [], statusLine: String? = nil, protocol_: String? = nil) {
        self.entries = entries
        self.statusLine = statusLine
        self.protocol_ = protocol_
    }

    /// Get a header value by name (case-insensitive)
    public func get(_ name: String) -> String? {
        let lower = name.lowercased()
        return entries.first(where: { $0.key.lowercased() == lower })?.value
    }

    /// Get header by name - alias matching Python's get_header
    public func getHeader(_ name: String) -> String? {
        return get(name)
    }

    /// All header names
    public var keys: [String] {
        entries.map { $0.key }
    }

    public subscript(name: String) -> String? {
        get { return get(name) }
    }
}

// MARK: - Parsing

extension WARCHeaders {
    /// Parse WARC record headers from a data block.
    /// Expected format:
    ///   WARC/1.0\r\n
    ///   Key: Value\r\n
    ///   ...
    ///   \r\n
    public static func parseWARC(from data: Data) -> WARCHeaders? {
        guard let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }
        return parseWARC(from: str)
    }

    public static func parseWARC(from string: String) -> WARCHeaders? {
        var lines = string.components(separatedBy: "\r\n")
        if lines.isEmpty { return nil }

        let versionLine = lines.removeFirst()
        var entries: [(String, String)] = []

        for line in lines {
            if line.isEmpty { continue }
            if let colonIdx = line.firstIndex(of: ":") {
                let key = String(line[line.startIndex..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                entries.append((key, value))
            }
        }

        return WARCHeaders(entries: entries, statusLine: versionLine)
    }

    /// Parse HTTP response headers.
    /// Expected format:
    ///   HTTP/1.1 200 OK\r\n
    ///   Key: Value\r\n
    ///   ...
    ///   \r\n
    public static func parseHTTPResponse(from data: Data) -> WARCHeaders? {
        guard let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }
        return parseHTTPResponse(from: str)
    }

    public static func parseHTTPResponse(from string: String) -> WARCHeaders? {
        var lines = string.components(separatedBy: "\r\n")
        if lines.isEmpty { return nil }

        let statusLine = lines.removeFirst()

        // Extract status code
        var entries: [(String, String)] = []
        for line in lines {
            if line.isEmpty { continue }
            if let colonIdx = line.firstIndex(of: ":") {
                let key = String(line[line.startIndex..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                entries.append((key, value))
            }
        }

        // Parse status code from status line (e.g. "HTTP/1.1 200 OK")
        let parts = statusLine.split(separator: " ", maxSplits: 2)
        let statusCode = parts.count >= 2 ? String(parts[1]) : nil

        return WARCHeaders(entries: entries, statusLine: statusLine, protocol_: statusCode)
    }

    /// Parse HTTP request headers.
    /// Expected format:
    ///   GET / HTTP/1.1\r\n
    ///   Key: Value\r\n
    ///   ...
    ///   \r\n
    public static func parseHTTPRequest(from data: Data) -> WARCHeaders? {
        guard let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }
        return parseHTTPRequest(from: str)
    }

    public static func parseHTTPRequest(from string: String) -> WARCHeaders? {
        var lines = string.components(separatedBy: "\r\n")
        if lines.isEmpty { return nil }

        let requestLine = lines.removeFirst()

        var entries: [(String, String)] = []
        for line in lines {
            if line.isEmpty { continue }
            if let colonIdx = line.firstIndex(of: ":") {
                let key = String(line[line.startIndex..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                entries.append((key, value))
            }
        }

        // Extract method from request line (e.g. "GET / HTTP/1.1")
        let method = String(requestLine.split(separator: " ", maxSplits: 2).first ?? "")

        return WARCHeaders(entries: entries, statusLine: requestLine, protocol_: method)
    }
}
