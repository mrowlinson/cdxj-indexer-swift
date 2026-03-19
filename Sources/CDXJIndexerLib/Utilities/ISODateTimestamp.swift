import Foundation

/// Convert ISO 8601 date string to 14-digit timestamp.
/// "2013-12-26T10:11:12Z" → "20131226101112"
public func isoDateToTimestamp(_ isoDate: String) -> String {
    // Strip non-digit characters and take first 14 digits
    let digits = isoDate.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }
    let result = String(String.UnicodeScalarView(digits))
    if result.count >= 14 {
        return String(result.prefix(14))
    }
    // Pad with zeros if needed
    return result.padding(toLength: 14, withPad: "0", startingAt: 0)
}
