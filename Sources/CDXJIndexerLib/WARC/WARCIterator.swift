import Foundation

/// Iterator over WARC records in a file. Handles both plain .warc and .warc.gz files.
/// Tracks compressed offsets for gzipped files.
public final class WARCIterator: Sequence, IteratorProtocol {
    private let filePath: String
    private let fileHandle: FileHandle
    private let isGzip: Bool
    private var gzipStream: GzipStream?
    private var buffer = Data()
    private var done = false

    /// Current record's compressed offset in the file
    private var recordOffset: UInt64 = 0
    /// Previous record's offset (for length calculation)
    private var prevRecordOffset: UInt64 = 0

    /// Whether this is an ARC file
    private var isARC = false
    private var arcDetected = false

    /// The file handle for digest computation (accessible for record digest)
    public var rawFileHandle: FileHandle { fileHandle }

    public init(path: String) throws {
        self.filePath = path
        guard let fh = FileHandle(forReadingAtPath: path) else {
            throw WARCError.fileNotFound(path)
        }
        self.fileHandle = fh
        self.isGzip = isGzippedFile(at: path)

        if isGzip {
            // Re-open for gzip stream
            guard let gzFh = FileHandle(forReadingAtPath: path) else {
                throw WARCError.fileNotFound(path)
            }
            self.gzipStream = GzipStream(fileHandle: gzFh)
        }
    }

    /// Initialize from an in-memory Data (for testing or piped input)
    public init(data: Data) {
        self.filePath = ""
        self.fileHandle = FileHandle.nullDevice
        self.isGzip = isGzipped(data)

        if self.isGzip {
            // Write to temp file for GzipStream
            let tmp = NSTemporaryDirectory() + UUID().uuidString
            FileManager.default.createFile(atPath: tmp, contents: data)
            if let fh = FileHandle(forReadingAtPath: tmp) {
                self.gzipStream = GzipStream(fileHandle: fh)
            }
            try? FileManager.default.removeItem(atPath: tmp)
        } else {
            self.buffer = data
        }
    }

    deinit {
        fileHandle.closeFile()
    }

    // MARK: - Offset tracking

    /// Get the compressed offset of the most recently yielded record.
    public func getRecordOffset() -> UInt64 {
        return recordOffset
    }

    /// Get the compressed length of the most recently yielded record.
    public func getRecordLength() -> UInt64 {
        if isGzip {
            if let gz = gzipStream {
                let nextOffset = gz.memberOffset
                if nextOffset > recordOffset {
                    return nextOffset - recordOffset
                }
                // Last record: use compressedOffset (total consumed) or file size
                return gz.compressedOffset - recordOffset
            }
        }
        if prevRecordOffset > 0 && prevRecordOffset > recordOffset {
            return prevRecordOffset - recordOffset
        }
        // For uncompressed, use file position
        let currentPos = fileHandle.offsetInFile - UInt64(buffer.count)
        return currentPos > recordOffset ? currentPos - recordOffset : 0
    }

    // MARK: - Iterator

    public func next() -> WARCRecord? {
        while !done {
            if !arcDetected {
                arcDetected = true
                if let firstBytes = peekBytes(10) {
                    let str = String(data: firstBytes, encoding: .ascii) ?? ""
                    if str.hasPrefix("filedesc:") || (!str.hasPrefix("WARC/") && str.contains("://")) {
                        isARC = true
                    }
                }
            }

            if isARC {
                return parseNextARCRecord()
            } else {
                return parseNextWARCRecord()
            }
        }
        return nil
    }

    // MARK: - WARC Parsing

    private func parseNextWARCRecord() -> WARCRecord? {
        // Track offset for this record
        if isGzip, let gz = gzipStream {
            recordOffset = gz.memberOffset
        } else {
            recordOffset = fileHandle.offsetInFile
        }

        // Read until we find "WARC/"
        guard let headerBlock = readWARCHeaderBlock() else {
            done = true
            return nil
        }

        guard let warcHeaders = WARCHeaders.parseWARC(from: headerBlock) else {
            done = true
            return nil
        }

        let recType = warcHeaders.get("WARC-Type") ?? "unknown"
        let contentLength = Int(warcHeaders.get("Content-Length") ?? "0") ?? 0

        // Read content
        let content = readBytes(contentLength)

        // Skip \r\n\r\n after content
        _ = readBytes(4) // Skip \r\n\r\n record terminator

        var httpHeaders: WARCHeaders?
        var payload: Data?

        if recType == "response" || recType == "revisit" {
            // Parse HTTP response headers from content
            if let (headers, body) = splitHTTPHeaders(from: content, isResponse: true) {
                httpHeaders = headers
                payload = body
            } else {
                payload = content
            }
        } else if recType == "request" {
            // Parse HTTP request headers from content
            if let (headers, body) = splitHTTPHeaders(from: content, isResponse: false) {
                httpHeaders = headers
                payload = body
            } else {
                payload = content
            }
        } else {
            payload = content
        }

        let record = WARCRecord(recType: recType, recHeaders: warcHeaders, httpHeaders: httpHeaders)
        record.contentData = payload

        return record
    }

    /// Read the WARC header block (from "WARC/x.x" through the blank line).
    private func readWARCHeaderBlock() -> Data? {
        var headerData = Data()
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n

        while true {
            guard let line = readLine() else {
                if headerData.isEmpty { return nil }
                break
            }

            // Skip empty lines before WARC header
            if headerData.isEmpty {
                let str = String(data: line, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if str.isEmpty { continue }
                if !str.hasPrefix("WARC/") { continue }
            }

            headerData.append(line)

            // Check for double CRLF ending
            if headerData.count >= 4 {
                let tail = Data(headerData.suffix(4))
                if tail == separator {
                    return headerData
                }
            }
        }

        return headerData.isEmpty ? nil : headerData
    }

    /// Split HTTP headers from body in a WARC content block.
    private func splitHTTPHeaders(from data: Data, isResponse: Bool) -> (WARCHeaders, Data)? {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A])

        guard let range = data.range(of: separator) else {
            return nil
        }

        let headerData = data[data.startIndex..<range.lowerBound]
        let bodyData = data[range.upperBound...]

        let headers: WARCHeaders?
        if isResponse {
            headers = WARCHeaders.parseHTTPResponse(from: Data(headerData))
        } else {
            headers = WARCHeaders.parseHTTPRequest(from: Data(headerData))
        }

        guard let h = headers else { return nil }
        return (h, Data(bodyData))
    }

    // MARK: - ARC Parsing

    private func parseNextARCRecord() -> WARCRecord? {
        if isGzip, let gz = gzipStream {
            recordOffset = gz.memberOffset
        } else {
            // Account for any buffered data
            recordOffset = fileHandle.offsetInFile - UInt64(buffer.count)
        }

        // Skip blank lines
        var headerLine: Data?
        var headerStr = ""
        for i in 0..<100 {
            headerLine = readLine()
            guard let hl = headerLine else {
                done = true
                return nil
            }
            headerStr = String(data: hl, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !headerStr.isEmpty { break }
        }

        if headerStr.isEmpty {
            done = true
            return nil
        }

        // ARC header: URL IP-Address Archive-Date Content-Type Archive-Length
        // or filedesc://... header
        let parts = headerStr.split(separator: " ", omittingEmptySubsequences: true)

        if headerStr.hasPrefix("filedesc://") {
            // Skip filedesc record
            if parts.count >= 5, let len = Int(parts.last!) {
                _ = readBytes(len)
                // Skip trailing newline
                _ = readLine()
            }
            return next() // Re-enter through main next() to update offsets correctly
        }

        guard parts.count >= 5 else {
            done = true
            return nil
        }

        let url = String(parts[0])
        let ipAddress = String(parts[1])
        let archiveDate = String(parts[2])
        let contentType = String(parts[3])
        let archiveLength = Int(parts[parts.count - 1]) ?? 0

        // Read the content
        let content = readBytes(archiveLength)

        // Try to parse HTTP headers from content
        var httpHeaders: WARCHeaders?
        var payload: Data?

        if let (headers, body) = splitHTTPHeaders(from: content, isResponse: true) {
            httpHeaders = headers
            payload = body
        } else {
            payload = content
        }

        // Synthesize WARC headers
        let warcDate = arcDateToISO(archiveDate)
        let entries: [(String, String)] = [
            ("WARC-Type", "response"),
            ("WARC-Target-URI", url),
            ("WARC-Date", warcDate),
            ("WARC-IP-Address", ipAddress),
            ("Content-Type", contentType),
            ("Content-Length", String(archiveLength)),
        ]

        let recHeaders = WARCHeaders(entries: entries, statusLine: "WARC/1.0")
        let record = WARCRecord(recType: "response", recHeaders: recHeaders, httpHeaders: httpHeaders)
        record.contentData = payload

        // Skip trailing newline
        _ = readLine()

        return record
    }

    /// Convert ARC date (20140216050221) to ISO format (2014-02-16T05:02:21Z)
    private func arcDateToISO(_ date: String) -> String {
        guard date.count >= 14 else { return date }
        let d = date
        let idx = d.index(d.startIndex, offsetBy: 4)
        let idx2 = d.index(idx, offsetBy: 2)
        let idx3 = d.index(idx2, offsetBy: 2)
        let idx4 = d.index(idx3, offsetBy: 2)
        let idx5 = d.index(idx4, offsetBy: 2)
        let idx6 = d.index(idx5, offsetBy: 2)
        return "\(d[d.startIndex..<idx])-\(d[idx..<idx2])-\(d[idx2..<idx3])T\(d[idx3..<idx4]):\(d[idx4..<idx5]):\(d[idx5..<idx6])Z"
    }

    // MARK: - I/O Primitives

    private func readBytes(_ count: Int) -> Data {
        guard count > 0 else { return Data() }

        // Always drain buffer first (peekBytes may have stored data here)
        if !buffer.isEmpty {
            let toRead = Swift.min(count, buffer.count)
            let result = buffer.prefix(toRead)
            buffer = Data(buffer.dropFirst(toRead))
            if toRead == count {
                return Data(result)
            }
            // Need more bytes
            var data = Data(result)
            let remaining = count - toRead
            if isGzip, let gz = gzipStream {
                data.append(gz.readExact(remaining))
            } else {
                data.append(fileHandle.readData(ofLength: remaining))
            }
            return data
        }

        if isGzip, let gz = gzipStream {
            return gz.readExact(count)
        }

        return fileHandle.readData(ofLength: count)
    }

    private func readLine() -> Data? {
        // Always check buffer first (peekBytes may have stored data here)
        var line = Data()
        if !buffer.isEmpty {
            if let nlIdx = buffer.firstIndex(of: 0x0A) {
                let result = buffer[buffer.startIndex...nlIdx]
                buffer = Data(buffer[(nlIdx + 1)...])
                return Data(result)
            }
            // Buffer has no newline — take it all and continue reading
            line = buffer
            buffer = Data()
        }

        if isGzip, let gz = gzipStream {
            // Continue reading from gzip stream
            while true {
                let chunk = gz.read(maxLength: 1)
                if chunk.isEmpty { return line.isEmpty ? nil : line }
                line.append(chunk)
                if chunk[0] == 0x0A { return line }
            }
        }

        // Read from file byte by byte until newline
        while true {
            let byte = fileHandle.readData(ofLength: 1)
            if byte.isEmpty { return line.isEmpty ? nil : line }
            line.append(byte)
            if byte[0] == 0x0A { return line }
        }
    }

    private func peekBytes(_ count: Int) -> Data? {
        if isGzip, let gz = gzipStream {
            let data = gz.readExact(count)
            // Can't easily "unread" from gzip, so store in buffer for later
            // Actually this is problematic. Let's read and detect from the data.
            buffer.append(data)
            return data
        }

        if !buffer.isEmpty {
            return Data(buffer.prefix(count))
        }

        let data = fileHandle.readData(ofLength: count)
        if data.isEmpty { return nil }
        buffer.append(data)
        return data
    }
}

public enum WARCError: Error {
    case fileNotFound(String)
    case invalidFormat(String)
}
