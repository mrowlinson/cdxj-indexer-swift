import Foundation

/// Request-response pairing utilities.
/// The main pairing logic is in BufferingRecordIterator.swift.
/// This file provides additional helpers for request-response matching.

/// Check if a record has valid HTTP headers for pairing.
public func hasValidHTTPHeaders(_ record: WARCRecord) -> Bool {
    return record.httpHeaders != nil
}

/// Extract the HTTP method from a request record.
public func extractMethod(_ record: WARCRecord) -> String? {
    guard record.recType == "request" else { return nil }
    return record.httpHeaders?.protocol_
}
