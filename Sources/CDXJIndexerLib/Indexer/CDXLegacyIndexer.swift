import Foundation

/// Base class for space-delimited CDX output formats.
open class CDXLegacyIndexer: CDXJIndexer {
    open var cdxHeader: String { "" }
    open var cdxFields: [String] { [] }

    override func doWrite(urlkey: String, ts: String, index: [(String, String)], output: inout Any) {
        var dict: [String: String] = [:]
        for (k, v) in index { dict[k] = v }
        dict["urlkey"] = urlkey
        dict["timestamp"] = ts

        let line = cdxFields.map { dict[$0] ?? "-" }.joined(separator: " ")
        writeTo(&output, line + "\n")
    }

    override func writeHeader(output: inout Any) {
        writeTo(&output, cdxHeader + "\n")
    }

    override func getField(_ record: WARCRecord, name: String) -> String? {
        var value = super.getField(record, name: name)

        // For CDX legacy, strip the hash algorithm prefix from digest
        if name == "warc-payload-digest", let v = value {
            if let colonIdx = v.lastIndex(of: ":") {
                value = String(v[v.index(after: colonIdx)...])
            }
        }

        return value
    }
}
