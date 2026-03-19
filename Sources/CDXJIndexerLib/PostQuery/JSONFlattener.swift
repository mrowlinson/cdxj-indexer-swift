import Foundation

/// Recursively flatten JSON into key-value pairs with deduplication.
/// Matching Python cdxj-indexer's json_parse function.
public struct JSONFlattener {

    /// Flatten JSON data to URL-encoded query string.
    public static func flatten(_ data: Data) throws -> String {
        let string = data

        // Try parsing as single JSON
        do {
            let obj = try JSONSerialization.jsonObject(with: string)
            var result: [(String, String)] = []
            var dupes: [String: Int] = [:]
            parse(obj, name: "", into: &result, dupes: &dupes)
            return urlEncode(result)
        } catch {
            // Try JSON lines
            guard let str = String(data: string, encoding: .utf8), str.contains("\n") else {
                throw error
            }
            var result: [(String, String)] = []
            var dupes: [String: Int] = [:]
            for line in str.split(separator: "\n") {
                let lineData = Data(line.utf8)
                let obj = try JSONSerialization.jsonObject(with: lineData)
                parse(obj, name: "", into: &result, dupes: &dupes)
            }
            return urlEncode(result)
        }
    }

    private static func getKey(_ name: String, data: inout [(String, String)], dupes: inout [String: Int]) -> String {
        if !data.contains(where: { $0.0 == name }) {
            return name
        }
        if dupes[name] == nil {
            dupes[name] = 1
        }
        dupes[name]! += 1
        return "\(name).\(dupes[name]!)_"
    }

    private static func parse(_ obj: Any, name: String, into data: inout [(String, String)], dupes: inout [String: Int]) {
        if let dict = obj as? [String: Any] {
            for (key, value) in dict.sorted(by: { $0.key < $1.key }) {
                parse(value, name: key, into: &data, dupes: &dupes)
            }
        } else if let array = obj as? [Any] {
            for item in array {
                parse(item, name: name, into: &data, dupes: &dupes)
            }
        } else if !name.isEmpty {
            // Leaf value
            let key = getKey(name, data: &data, dupes: &dupes)
            let value: String
            if let str = obj as? String {
                value = str
            } else if let num = obj as? NSNumber {
                // Check if it's a boolean
                if CFGetTypeID(num) == CFBooleanGetTypeID() {
                    value = num.boolValue ? "True" : "False"
                } else if num.doubleValue == num.doubleValue.rounded() && abs(num.doubleValue) < 1e15 {
                    value = String(num.intValue)
                } else {
                    value = String(describing: num)
                }
            } else if obj is NSNull {
                value = "None"
            } else {
                value = String(describing: obj)
            }
            data.append((key, value))
        }
    }

    /// URL-encode key=value pairs, matching Python's urlencode behavior.
    private static func urlEncode(_ pairs: [(String, String)]) -> String {
        pairs.map { key, value in
            let encodedKey = percentEncode(key)
            let encodedValue = percentEncode(value)
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
    }

    private static func percentEncode(_ string: String) -> String {
        // Match Python's urllib.parse.urlencode: encode everything except unreserved chars
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }
}
