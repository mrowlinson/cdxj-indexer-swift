import Foundation
#if canImport(zlib)
import zlib
#endif
import CryptoKit

/// Block gzip compression writer with metadata index.
/// Groups N lines into gzip blocks and writes an index mapping SURT keys to offset/length.
public final class CompressedWriter {
    private var indexOut: Any
    private let dataOut: FileHandle
    private let dataOutName: String
    private let digestRecords: Bool

    private var block: [String] = []
    private var offset = 0
    private var prefix = ""
    private let numLines: Int

    public init(indexOut: inout Any, dataOut: FileHandle, dataOutName: String = "",
                numLines: Int = 300, digestRecords: Bool = false) {
        self.indexOut = indexOut
        self.dataOut = dataOut
        self.dataOutName = dataOutName
        self.numLines = numLines
        self.digestRecords = digestRecords
    }

    private func writeHeader() {
        let meta = "{\"format\": \"cdxj-gzip-1.0\", \"filename\": \"\(dataOutName)\"}"
        let line = "!meta 0 \(meta)\n"
        writeToIndex(line)
    }

    public func write(_ line: String) {
        if block.isEmpty {
            // Extract prefix (everything before the JSON)
            if let braceIdx = line.firstIndex(of: "{") {
                prefix = String(line[line.startIndex..<braceIdx]).trimmingCharacters(in: .whitespaces)
            } else {
                prefix = line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if offset == 0 {
                writeHeader()
            }
        }

        block.append(line)

        if block.count == numLines {
            flush()
        }
    }

    public func flush() {
        guard !block.isEmpty else { return }

        let content = block.joined()
        let contentData = Data(content.utf8)

        // Gzip compress
        let compressed = gzipCompress(contentData)

        let length = compressed.count
        var digest: String?
        if digestRecords {
            digest = "sha256:" + sha256Hex(compressed)
        }

        // Write compressed data
        dataOut.write(compressed)

        // Write index line
        var indexJSON: [String: Any] = ["offset": offset, "length": length]
        if let d = digest { indexJSON["digest"] = d }

        let jsonStr = indexJSONString(offset: offset, length: length, digest: digest)
        let indexLine = "\(prefix) \(jsonStr)\n"
        writeToIndex(indexLine)

        offset += length
        block = []
    }

    private func indexJSONString(offset: Int, length: Int, digest: String?) -> String {
        if let d = digest {
            return "{\"offset\": \(offset), \"length\": \(length), \"digest\": \"\(d)\"}"
        }
        return "{\"offset\": \(offset), \"length\": \(length)}"
    }

    private func gzipCompress(_ data: Data) -> Data {
        var stream = z_stream()

        deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED,
                     15 + 16, 8, Z_DEFAULT_STRATEGY,
                     ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))

        let bufSize = data.count + 256
        let inputBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
        let outputBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { inputBuf.deallocate(); outputBuf.deallocate() }

        data.copyBytes(to: inputBuf, count: data.count)
        stream.next_in = inputBuf
        stream.avail_in = uInt(data.count)
        stream.next_out = outputBuf
        stream.avail_out = uInt(bufSize)

        deflate(&stream, Z_FINISH)
        let compressedSize = bufSize - Int(stream.avail_out)
        deflateEnd(&stream)

        return Data(UnsafeBufferPointer(start: outputBuf, count: compressedSize))
    }

    private func writeToIndex(_ string: String) {
        if let fh = indexOut as? FileHandle {
            fh.write(Data(string.utf8))
        } else if let so = indexOut as? StringOutput {
            so.write(string)
        }
    }
}
