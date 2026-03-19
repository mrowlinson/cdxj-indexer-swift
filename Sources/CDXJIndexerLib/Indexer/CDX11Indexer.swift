import Foundation

/// CDX 1.1 format indexer (11 space-delimited fields).
public final class CDX11Indexer: CDXLegacyIndexer {
    override public var cdxHeader: String {
        " CDX N b a m s k r M S V g"
    }

    override public var cdxFields: [String] {
        ["urlkey", "timestamp", "url", "mime", "status", "digest", "redirect", "meta", "length", "offset", "filename"]
    }
}
