import Foundation

/// A parsed WARC or ARC record.
public class WARCRecord {
    /// Record type: "warcinfo", "response", "request", "revisit", "resource", "metadata", etc.
    public var recType: String

    /// WARC record headers
    public var recHeaders: WARCHeaders

    /// HTTP headers (for response/request records)
    public var httpHeaders: WARCHeaders?

    /// Raw payload data (after HTTP headers for response/request, or full content for others)
    public var contentData: Data?

    /// Compressed file offset of this record's gzip member
    public var fileOffset: UInt64 = 0

    /// Compressed length of this record's gzip member
    public var fileLength: UInt64 = 0

    /// Buffered content stream for POST query extraction
    public var bufferedStream: Data?

    /// Paired request record (set by request-response pairing)
    public var req: WARCRecord?

    /// SURT url key (may be modified by POST append)
    public var urlkey: String?

    /// POST request body (extracted query string)
    public var requestBody: String?

    /// HTTP method (for POST append)
    public var method: String?

    /// Record-level digest (SHA-256 of raw compressed bytes)
    public var recordDigest: String?

    /// Content length from WARC headers
    public var contentLength: Int {
        if let cl = recHeaders.get("Content-Length"), let n = Int(cl) {
            return n
        }
        return 0
    }

    public init(recType: String, recHeaders: WARCHeaders, httpHeaders: WARCHeaders? = nil) {
        self.recType = recType
        self.recHeaders = recHeaders
        self.httpHeaders = httpHeaders
    }

    /// Get HTTP status code as string
    public var httpStatus: String? {
        httpHeaders?.protocol_
    }
}
