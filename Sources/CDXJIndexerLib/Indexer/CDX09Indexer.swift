import Foundation

/// CDX 0.9 format indexer (9 space-delimited fields).
public final class CDX09Indexer: CDXLegacyIndexer {
    override public var cdxHeader: String {
        " CDX N b a m s k r V g"
    }

    override public var cdxFields: [String] {
        ["urlkey", "timestamp", "url", "mime", "status", "digest", "redirect", "offset", "filename"]
    }
}
