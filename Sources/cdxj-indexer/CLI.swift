import ArgumentParser
import CDXJIndexerLib
import Foundation

@main
struct CDXJIndexerCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cdxj-indexer",
        abstract: "Index WARC/ARC web archive files to CDX/CDXJ format"
    )

    @Argument(help: "Input WARC/ARC files or directories")
    var inputs: [String]

    @Option(name: [.short, .long], help: "Output file (default: stdout)")
    var output: String?

    @Flag(name: .customShort("9"), help: "CDX 0.9 format")
    var cdx09 = false

    @Flag(name: [.customLong("cdx11"), .customLong("11")], help: "CDX 1.1 format")
    var cdx11 = false

    @Option(name: [.short, .long], help: "Additional fields (comma-separated)")
    var fields: String?

    @Option(name: .customLong("replace-fields"), help: "Replace default fields")
    var replaceFields: String?

    @Option(help: "Record types (\"all\" or CSV)")
    var records: String?

    @Option(name: .customLong("dir-root"), help: "Root directory for relative paths")
    var dirRoot: String?

    @Flag(name: [.short, .customLong("post-append")], help: "Append POST/PUT data as URL query")
    var postAppend = false

    @Flag(name: [.short, .long], help: "Sort output by SURT key")
    var sort = false

    @Option(name: [.short, .long], help: "Gzip block compression output file")
    var compress: String?

    @Option(name: [.short, .long], help: "Lines per compression block (default 300)")
    var lines: Int = 300

    @Flag(name: [.short, .customLong("digest-records")], help: "SHA256 record digests")
    var digestRecords = false

    func run() throws {
        let cls: CDXJIndexer.Type
        if cdx11 {
            cls = CDX11Indexer.self
        } else if cdx09 {
            cls = CDX09Indexer.self
        } else {
            cls = CDXJIndexer.self
        }

        let indexer = cls.init(
            output: output,
            inputs: inputs as [Any],
            postAppend: postAppend,
            sort: sort,
            compress: compress as Any?,
            lines: lines,
            fields: fields,
            replaceFields: replaceFields,
            records: records,
            dirRoot: dirRoot,
            digestRecords: digestRecords
        )

        indexer.processAll()
    }
}
