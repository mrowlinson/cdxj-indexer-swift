import Foundation
#if canImport(zlib)
import zlib
#endif

/// Multi-member gzip decompressor that tracks compressed byte offsets per member.
public final class GzipStream {
    private let fileHandle: FileHandle
    private let fileSize: UInt64
    private var stream = z_stream()
    private var inputBuffer: UnsafeMutablePointer<UInt8>
    private var outputBuffer: UnsafeMutablePointer<UInt8>
    private var initialized = false
    private var finished = false
    private var leftoverAvailIn: uInt = 0

    /// Compressed offset where the current gzip member starts
    public private(set) var memberOffset: UInt64 = 0
    /// Total compressed bytes consumed so far
    public private(set) var compressedOffset: UInt64 = 0
    /// Whether we just crossed a member boundary
    public private(set) var atMemberBoundary = false

    private let bufferSize = 65536

    public init(fileHandle: FileHandle) {
        self.fileHandle = fileHandle
        self.fileSize = fileHandle.seekToEndOfFile()
        fileHandle.seek(toFileOffset: 0)
        self.inputBuffer = .allocate(capacity: 65536)
        self.outputBuffer = .allocate(capacity: 65536)
    }

    deinit {
        if initialized { inflateEnd(&stream) }
        inputBuffer.deallocate()
        outputBuffer.deallocate()
    }

    private func initInflate() throws {
        stream = z_stream()
        stream.next_in = nil
        stream.avail_in = 0
        // Use 15 + 16 (gzip only) instead of 15 + 32 (auto-detect) to ensure
        // Z_STREAM_END is returned at each gzip member boundary.
        let ret = inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard ret == Z_OK else { throw GzipError.initFailed(ret) }
        initialized = true
    }

    private func fillInputIfNeeded() throws {
        guard stream.avail_in == 0 else { return }
        let data = fileHandle.readData(ofLength: bufferSize)
        guard !data.isEmpty else { throw GzipError.unexpectedEOF }
        data.copyBytes(to: inputBuffer, count: data.count)
        stream.avail_in = uInt(data.count)
        stream.next_in = inputBuffer
    }

    /// Read up to `maxLength` decompressed bytes. Returns empty Data at EOF.
    public func read(maxLength: Int) -> Data {
        if finished { return Data() }
        do {
            if !initialized {
                try initInflate()
            }
            try fillInputIfNeeded()
            return try decompress(maxLength: maxLength)
        } catch {
            finished = true
            return Data()
        }
    }

    /// Read decompressed bytes with default buffer size.
    public func readChunk() -> Data {
        return read(maxLength: bufferSize)
    }

    /// Read a line terminated by \n. Returns nil at EOF.
    public func readLine() -> Data? {
        var line = Data()
        while true {
            let chunk = read(maxLength: 1)
            if chunk.isEmpty { return line.isEmpty ? nil : line }
            line.append(chunk)
            if chunk[0] == 0x0A { return line }
        }
    }

    /// Read exactly `count` decompressed bytes. May return fewer at EOF.
    public func readExact(_ count: Int) -> Data {
        var result = Data()
        result.reserveCapacity(count)
        var remaining = count
        while remaining > 0 {
            let chunk = read(maxLength: remaining)
            if chunk.isEmpty { break }
            result.append(chunk)
            remaining -= chunk.count
        }
        return result
    }

    private func decompress(maxLength: Int) throws -> Data {
        let outSize = min(maxLength, bufferSize)
        stream.avail_out = uInt(outSize)
        stream.next_out = outputBuffer

        let availInBefore = stream.avail_in
        let ret = inflate(&stream, Z_NO_FLUSH)
        let consumed = Int(availInBefore) - Int(stream.avail_in)
        compressedOffset += UInt64(consumed)

        let produced = outSize - Int(stream.avail_out)

        if ret == Z_STREAM_END {
            // Save leftover input count before ending
            let leftover = stream.avail_in
            inflateEnd(&stream)
            initialized = false

            let nextMemberOffset = compressedOffset

            // Check for more gzip members
            if leftover > 0 || fileHandle.offsetInFile < fileSize {
                if leftover > 0 {
                    // Seek back to where the next member starts in the file
                    fileHandle.seek(toFileOffset: fileHandle.offsetInFile - UInt64(leftover))
                }
                // Try to init next member
                do {
                    try initInflate()
                    try fillInputIfNeeded()
                    memberOffset = nextMemberOffset
                    atMemberBoundary = true
                } catch {
                    // No more valid members
                    finished = true
                }
            } else {
                finished = true
            }

            if produced > 0 {
                return Data(UnsafeBufferPointer(start: outputBuffer, count: produced))
            }
            // No data produced at member boundary — if not finished, continue to next member
            if !finished {
                return try decompress(maxLength: maxLength)
            }
            return Data()
        }

        if ret != Z_OK && ret != Z_BUF_ERROR {
            throw GzipError.inflateFailed(ret)
        }

        atMemberBoundary = false

        if produced == 0 && !finished {
            try fillInputIfNeeded()
            return try decompress(maxLength: maxLength)
        }

        return Data(UnsafeBufferPointer(start: outputBuffer, count: produced))
    }
}

public enum GzipError: Error {
    case initFailed(Int32)
    case inflateFailed(Int32)
    case unexpectedEOF
}

public func isGzipped(_ data: Data) -> Bool {
    data.count >= 2 && data[0] == 0x1F && data[1] == 0x8B
}

public func isGzippedFile(at path: String) -> Bool {
    guard let fh = FileHandle(forReadingAtPath: path) else { return false }
    defer { fh.closeFile() }
    let header = fh.readData(ofLength: 2)
    return isGzipped(header)
}
