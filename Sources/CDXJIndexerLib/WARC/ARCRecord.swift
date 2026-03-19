import Foundation

/// ARC format parsing utilities.
/// ARC records are handled inline within WARCIterator.
/// This file provides helpers for ARC-specific format details.

/// Parse an ARC header line into components.
public struct ARCHeaderLine {
    public let url: String
    public let ipAddress: String
    public let archiveDate: String
    public let contentType: String
    public let archiveLength: Int

    public init?(line: String) {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 5 else { return nil }

        self.url = String(parts[0])
        self.ipAddress = String(parts[1])
        self.archiveDate = String(parts[2])
        self.contentType = String(parts[3])
        self.archiveLength = Int(parts[parts.count - 1]) ?? 0
    }

    public var isFileDesc: Bool {
        url.hasPrefix("filedesc://")
    }
}
