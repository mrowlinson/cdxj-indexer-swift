import Foundation

/// Main CDXJ indexer. Processes WARC/ARC files and outputs CDXJ index records.
open class CDXJIndexer {
    // Field name mapping (internal → JSON key)
    public static let fieldNames: [String: String] = [
        "warc-target-uri": "url",
        "http:status": "status",
        "warc-payload-digest": "digest",
        "req.http:referer": "referrer",
        "req.http:method": "method",
        "record-digest": "recordDigest",
    ]

    // Reverse mapping (JSON key → internal)
    public static let invFieldNames: [String: String] = {
        var inv: [String: String] = [:]
        for (k, v) in fieldNames { inv[v] = k }
        return inv
    }()

    public static let defaultFields = [
        "warc-target-uri",
        "mime",
        "http:status",
        "warc-payload-digest",
        "length",
        "offset",
        "filename",
    ]

    public static let defaultRecords = ["response", "revisit", "resource", "metadata"]

    public static let allowedExtensions = [".arc", ".arc.gz", ".warc", ".warc.gz"]

    public static let defaultNumLines = 300

    private static let reSpace = try! NSRegularExpression(pattern: "[;\\s]")

    // Configuration
    public let fields: [String]
    public let inputs: [String]
    public var output: Any // FileHandle or TextOutputStream
    public let postAppend: Bool
    public let sort: Bool
    public let compress: Any? // String path, FileHandle, or Bool
    public let numLines: Int
    public let maxSortBuffSize: Int?
    public let dataOutName: String?
    public let forceFilename: String?
    public var includeRecords: [String]?
    public let dirRoot: String?
    public let digestRecords: Bool
    public let collectRecords: Bool

    private var currFilename: String = ""

    public required init(
        output: Any?,
        inputs: [Any],
        postAppend: Bool = false,
        sort: Bool = false,
        compress: Any? = nil,
        lines: Int = defaultNumLines,
        maxSortBuffSize: Int? = nil,
        dataOutName: String? = nil,
        filename: String? = nil,
        fields: String? = nil,
        replaceFields: String? = nil,
        records: String? = nil,
        dirRoot: String? = nil,
        digestRecords: Bool = false
    ) {
        self.output = output ?? FileHandle.standardOutput
        self.postAppend = postAppend
        self.sort = sort
        self.compress = compress
        self.numLines = lines
        self.maxSortBuffSize = maxSortBuffSize
        self.dataOutName = dataOutName
        self.forceFilename = filename
        self.dirRoot = dirRoot
        self.digestRecords = digestRecords

        // Parse fields
        self.fields = CDXJIndexer.parseFields(
            fields: fields,
            replaceFields: replaceFields,
            digestRecords: digestRecords
        )

        // Parse inputs - expand directories
        self.inputs = CDXJIndexer.expandInputs(inputs)

        // Parse record filter
        if let records = records {
            if records == "all" {
                self.includeRecords = nil
            } else {
                self.includeRecords = records.split(separator: ",").map(String.init)
            }
        } else {
            self.includeRecords = Self.defaultRecords
        }

        // Determine if we need to collect/buffer records
        self.collectRecords = postAppend || self.fields.contains(where: { $0.hasPrefix("req.http:") })
    }

    // MARK: - Field parsing

    static func parseFields(fields: String?, replaceFields: String?, digestRecords: Bool) -> [String] {
        var result: [String]
        let addFields: String?

        if let rf = replaceFields {
            result = []
            addFields = rf
        } else {
            result = defaultFields
            addFields = fields
        }

        if digestRecords && !result.contains("record-digest") {
            result.append("record-digest")
        }

        if let af = addFields {
            for field in af.split(separator: ",") {
                let f = String(field)
                result.append(invFieldNames[f] ?? f)
            }
        }

        return result
    }

    // MARK: - Input expansion

    static func expandInputs(_ inputs: [Any]) -> [String] {
        var result: [String] = []
        for input in inputs {
            if let path = input as? String {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue {
                    // Walk directory
                    if let enumerator = FileManager.default.enumerator(atPath: path) {
                        while let file = enumerator.nextObject() as? String {
                            if allowedExtensions.contains(where: { file.hasSuffix($0) }) {
                                result.append((path as NSString).appendingPathComponent(file))
                            }
                        }
                    }
                } else {
                    result.append(path)
                }
            }
        }
        return result
    }

    // MARK: - Processing

    public func processAll() {
        var outputWriter: Any = self.output

        if compress != nil {
            // Set up compressed writer
            if let compressPath = compress as? String {
                var actualPath = compressPath
                if URL(fileURLWithPath: compressPath).pathExtension.isEmpty {
                    actualPath += ".cdxj.gz"
                }
                if let dataOut = FileHandle(forWritingAtPath: actualPath) ??
                    { FileManager.default.createFile(atPath: actualPath, contents: nil); return FileHandle(forWritingAtPath: actualPath) }() {
                    let cw = CompressedWriter(
                        indexOut: &outputWriter,
                        dataOut: dataOut,
                        dataOutName: actualPath,
                        numLines: numLines,
                        digestRecords: digestRecords
                    )
                    outputWriter = cw
                }
            } else if let fh = compress as? FileHandle {
                let cw = CompressedWriter(
                    indexOut: &outputWriter,
                    dataOut: fh,
                    dataOutName: dataOutName ?? "",
                    numLines: numLines,
                    digestRecords: digestRecords
                )
                outputWriter = cw
            }
        }

        if sort {
            let sw = SortingWriter(out: &outputWriter, maxSortBuffSize: maxSortBuffSize)
            outputWriter = sw
        }

        for input in inputs {
            processOne(input: input, output: &outputWriter)
        }

        if let sw = outputWriter as? SortingWriter {
            sw.flush()
        }
        if let cw = outputWriter as? CompressedWriter {
            cw.flush()
        }
    }

    func processOne(input: String, output: inout Any) {
        currFilename = forceFilename ?? resolveRelPath(input)

        guard let iter = try? WARCIterator(path: input) else { return }

        writeHeader(output: &output)

        if collectRecords {
            var bufIter = BufferingRecordIterator(
                recordIter: iter,
                postAppend: postAppend,
                digestReader: digestRecords ? iter.rawFileHandle : nil,
                urlKeyFunc: { [weak self] url in self?.getURLKey(url) ?? url }
            )
            while let record = bufIter.next() {
                if shouldInclude(record) {
                    processIndexEntry(record: record, output: &output)
                }
            }
        } else {
            for record in iter {
                if shouldInclude(record) {
                    record.fileOffset = iter.getRecordOffset()
                    record.fileLength = iter.getRecordLength()
                    processIndexEntry(record: record, output: &output)
                }
            }
        }
    }

    func shouldInclude(_ record: WARCRecord) -> Bool {
        guard let include = includeRecords else { return true }
        if !include.contains(record.recType) { return false }

        // Filter out warc-fields resource/metadata by default
        if include == Self.defaultRecords &&
           (record.recType == "resource" || record.recType == "metadata") &&
           record.recHeaders.get("Content-Type") == "application/warc-fields" {
            return false
        }

        return true
    }

    // MARK: - Field extraction

    func getField(_ record: WARCRecord, name: String) -> String? {
        if name == "mime" {
            return getMimeField(record)
        }

        if name == "filename" {
            return currFilename
        }

        if name == "offset" { return String(record.fileOffset) }
        if name == "length" { return String(record.fileLength) }
        if name == "record-digest" { return record.recordDigest }

        if collectRecords {
            if name.hasPrefix("req.http:") {
                return getReqField(name, record: record)
            }
        }

        // HTTP status special case — only for response/revisit, not request
        if name == "http:status" {
            if record.recType == "response" || record.recType == "revisit" {
                return record.httpHeaders?.protocol_
            }
            return nil
        }

        // Standard HTTP header fields
        if name.hasPrefix("http:") {
            let headerName = String(name.dropFirst(5))
            return record.httpHeaders?.get(headerName)
        }

        if name == "warc-payload-digest" {
            return getDigest(record)
        }

        // Generic WARC header lookup
        return record.recHeaders.get(name) ?? record.recHeaders.get("WARC-\(name.capitalized)")
            ?? record.recHeaders.get(warcHeaderName(name))
    }

    private func warcHeaderName(_ name: String) -> String {
        // Convert "warc-target-uri" to "WARC-Target-URI"
        let parts = name.split(separator: "-")
        return parts.map { part in
            let s = String(part)
            return s == "warc" ? "WARC" : s == "uri" ? "URI" : s == "id" ? "ID" : s.capitalized
        }.joined(separator: "-")
    }

    private func getMimeField(_ record: WARCRecord) -> String? {
        if record.recType == "revisit" {
            return "warc/revisit"
        } else if record.recType == "response" || record.recType == "request" {
            if let ct = record.httpHeaders?.get("Content-Type") {
                return splitMime(ct)
            }
            return nil
        } else {
            if let ct = record.recHeaders.get("Content-Type") {
                return splitMime(ct)
            }
            return nil
        }
    }

    private func splitMime(_ value: String) -> String {
        // Split on semicolon or whitespace, take first part
        let range = NSRange(value.startIndex..., in: value)
        if let match = Self.reSpace.firstMatch(in: value, range: range) {
            let idx = value.index(value.startIndex, offsetBy: match.range.location)
            return String(value[..<idx]).trimmingCharacters(in: .whitespaces)
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    private func getReqField(_ name: String, record: WARCRecord) -> String? {
        let req: WARCRecord?
        if record.req != nil {
            req = record.req
        } else if record.recType == "request" {
            req = record
        } else {
            return nil
        }

        if name == "req.http:method" {
            return req?.httpHeaders?.protocol_
        }
        let headerName = String(name.dropFirst(9)) // Drop "req.http:"
        return req?.httpHeaders?.get(headerName)
    }

    private func getDigest(_ record: WARCRecord) -> String? {
        var value = record.recHeaders.get("WARC-Payload-Digest")
        if value == nil {
            // Compute digest from payload
            if let payload = record.contentData {
                value = "sha1:" + sha1Base32(payload)
            }
        }
        return value
    }

    // MARK: - Output

    func processIndexEntry(record: WARCRecord, output: inout Any) {
        var index: [(String, String)] = []

        for field in fields {
            if let value = getField(record, name: field), !value.isEmpty {
                let jsonKey = Self.fieldNames[field] ?? field
                index.append((jsonKey, value))
            }
        }

        writeLine(index: index, record: record, output: &output)
    }

    func writeLine(index: [(String, String)], record: WARCRecord, output: inout Any) {
        let url = index.first(where: { $0.0 == "url" })?.1
            ?? record.recHeaders.get("WARC-Target-URI")

        let dt = record.recHeaders.get("WARC-Date") ?? ""
        let ts = isoDateToTimestamp(dt)

        let urlkey: String
        if let rk = record.urlkey {
            urlkey = rk
        } else if let url = url {
            urlkey = getURLKey(url)
        } else {
            urlkey = "-"
        }

        var fullIndex = index
        if let rb = record.requestBody {
            fullIndex.append(("requestBody", rb))
        }
        if let m = record.method {
            fullIndex.append(("method", m))
        }

        doWrite(urlkey: urlkey, ts: ts, index: fullIndex, output: &output)
    }

    func doWrite(urlkey: String, ts: String, index: [(String, String)], output: inout Any) {
        // Build JSON object preserving order
        let jsonStr = orderedJSON(index)
        let line = "\(urlkey) \(ts) \(jsonStr)\n"
        writeTo(&output, line)
    }

    func writeHeader(output: inout Any) {
        // CDXJ has no header; overridden by CDXLegacy
    }

    public func getURLKey(_ url: String) -> String {
        let key = SURT.surt(url)
        return key
    }

    // MARK: - Path resolution

    func resolveRelPath(_ filename: String) -> String {
        if let root = dirRoot {
            let url = URL(fileURLWithPath: filename)
            let rootURL = URL(fileURLWithPath: root)
            // Compute relative path
            let absFile = url.standardizedFileURL.path
            let absRoot = rootURL.standardizedFileURL.path
            if absFile.hasPrefix(absRoot) {
                var rel = String(absFile.dropFirst(absRoot.count))
                if rel.hasPrefix("/") { rel = String(rel.dropFirst()) }
                return rel
            }
            // Fallback to relativePath
            return url.relativePath
        }
        return URL(fileURLWithPath: filename).lastPathComponent
    }

    // MARK: - Helpers

    func orderedJSON(_ pairs: [(String, String)]) -> String {
        var parts: [String] = []
        for (key, value) in pairs {
            let escapedKey = jsonEscape(key)
            let escapedValue = jsonEscape(value)
            parts.append("\"\(escapedKey)\": \"\(escapedValue)\"")
        }
        return "{" + parts.joined(separator: ", ") + "}"
    }

    private func jsonEscape(_ string: String) -> String {
        var result = ""
        for char in string {
            switch char {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default: result.append(char)
            }
        }
        return result
    }

    func writeTo(_ output: inout Any, _ string: String) {
        if let fh = output as? FileHandle {
            fh.write(Data(string.utf8))
        } else if var sw = output as? SortingWriter {
            sw.write(string)
        } else if var cw = output as? CompressedWriter {
            cw.write(string)
        } else if var stream = output as? StringOutput {
            stream.write(string)
        }
    }
}

/// Simple string output collector for testing.
public class StringOutput {
    public var value = ""

    public init() {}

    public func write(_ string: String) {
        value += string
    }
}
