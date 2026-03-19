import Foundation

/// Accumulates lines, sorts them, and writes with deduplication.
/// Uses external merge sort when buffer exceeds threshold.
public final class SortingWriter {
    public static let maxSortBuffSizeDefault = 1024 * 1024 * 32 // 32 MB

    private var out: Any
    private var sortedList: [String] = []
    private var count = 0
    private let maxSortBuffSize: Int
    private var tmpFiles: [String] = []

    public init(out: inout Any, maxSortBuffSize: Int? = nil) {
        self.out = out
        self.maxSortBuffSize = maxSortBuffSize ?? Self.maxSortBuffSizeDefault
    }

    public func write(_ line: String) {
        sortedList.append(line)
        count += line.utf8.count

        if count > maxSortBuffSize {
            tmpFiles.append(writeToTemp())
            sortedList = []
            count = 0
        }
    }

    public func flush() {
        if tmpFiles.isEmpty {
            sortedList.sort()
            writeToOutput(sortedList.makeIterator())
            return
        }

        if !sortedList.isEmpty {
            tmpFiles.append(writeToTemp())
            sortedList = []
            count = 0
        }

        // Merge sort from temp files
        var fileHandles: [(handle: FileHandle, currentLine: String?, path: String)] = []

        for path in tmpFiles {
            guard let fh = FileHandle(forReadingAtPath: path) else { continue }
            let line = readLine(from: fh)
            fileHandles.append((fh, line, path))
        }

        // Heap merge
        mergeAndWrite(&fileHandles)

        // Cleanup
        for item in fileHandles {
            item.handle.closeFile()
            try? FileManager.default.removeItem(atPath: item.path)
        }
    }

    private func writeToTemp() -> String {
        sortedList.sort()
        let path = NSTemporaryDirectory() + "cdxj_sort_\(UUID().uuidString).tmp"
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let fh = FileHandle(forWritingAtPath: path) else { return path }
        var lastLine: String?
        for line in sortedList {
            if line != lastLine {
                fh.write(Data(line.utf8))
            }
            lastLine = line
        }
        fh.closeFile()
        return path
    }

    private func mergeAndWrite(_ files: inout [(handle: FileHandle, currentLine: String?, path: String)]) {
        var lastLine: String?

        while true {
            // Find the minimum line
            var minIdx = -1
            var minLine: String?

            for (i, file) in files.enumerated() {
                guard let line = file.currentLine else { continue }
                if minLine == nil || line < minLine! {
                    minLine = line
                    minIdx = i
                }
            }

            guard let line = minLine, minIdx >= 0 else { break }

            if line != lastLine {
                writeString(line)
            }
            lastLine = line

            // Advance the file that had the minimum
            files[minIdx].currentLine = readLine(from: files[minIdx].handle)
        }
    }

    private func readLine(from fh: FileHandle) -> String? {
        var lineData = Data()
        while true {
            let byte = fh.readData(ofLength: 1)
            if byte.isEmpty {
                return lineData.isEmpty ? nil : String(data: lineData, encoding: .utf8)
            }
            lineData.append(byte)
            if byte[0] == 0x0A { // \n
                return String(data: lineData, encoding: .utf8)
            }
        }
    }

    private func writeToOutput<I: IteratorProtocol>(_ iterator: I) where I.Element == String {
        var iter = iterator
        var lastLine: String?
        while let line = iter.next() {
            if line != lastLine {
                writeString(line)
            }
            lastLine = line
        }
    }

    private func writeString(_ string: String) {
        if let fh = out as? FileHandle {
            fh.write(Data(string.utf8))
        } else if let so = out as? StringOutput {
            so.write(string)
        } else if let cw = out as? CompressedWriter {
            cw.write(string)
        }
    }
}
