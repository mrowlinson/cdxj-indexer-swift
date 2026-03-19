import Foundation
import CryptoKit

/// Compute SHA-256 hex digest of data.
public func sha256Hex(_ data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return digest.map { String(format: "%02x", $0) }.joined()
}

/// Compute SHA-256 hex digest reading from a stream in chunks.
public func sha256Hex(reading fileHandle: FileHandle, offset: UInt64, length: UInt64) -> String {
    let saved = fileHandle.offsetInFile
    fileHandle.seek(toFileOffset: offset)
    var hasher = SHA256()
    var remaining = length
    let chunkSize = 65536
    while remaining > 0 {
        let toRead = min(remaining, UInt64(chunkSize))
        let data = fileHandle.readData(ofLength: Int(toRead))
        if data.isEmpty { break }
        hasher.update(data: data)
        remaining -= UInt64(data.count)
    }
    fileHandle.seek(toFileOffset: saved)
    let digest = hasher.finalize()
    return digest.map { String(format: "%02x", $0) }.joined()
}

/// Compute SHA-1 base32 digest (matching warcio's format: "sha1:XXXXX")
public func sha1Base32(_ data: Data) -> String {
    let digest = Insecure.SHA1.hash(data: data)
    let bytes = Array(digest)
    return base32Encode(bytes)
}

/// RFC 4648 base32 encoding (uppercase, no padding)
private func base32Encode(_ data: [UInt8]) -> String {
    let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    var result = ""
    var buffer: UInt64 = 0
    var bitsLeft = 0

    for byte in data {
        buffer = (buffer << 8) | UInt64(byte)
        bitsLeft += 8
        while bitsLeft >= 5 {
            bitsLeft -= 5
            let index = Int((buffer >> bitsLeft) & 0x1F)
            result.append(alphabet[index])
        }
    }
    if bitsLeft > 0 {
        let index = Int((buffer << (5 - bitsLeft)) & 0x1F)
        result.append(alphabet[index])
    }
    return result
}
