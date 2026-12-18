import XCTest
@testable import CDXJIndexerLib

final class CDXJIndexerTests: XCTestCase {
    static let testDir: String = {
        if let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) {
            return url.path
        }
        return ""
    }()

    func fixturesPath(_ filename: String) -> String {
        return (Self.testDir as NSString).appendingPathComponent(filename)
    }

    func indexFile(_ filename: String, cdx09: Bool = false, cdx11: Bool = false,
                   postAppend: Bool = false, sort: Bool = false,
                   fields: String? = nil, replaceFields: String? = nil,
                   records: String? = nil, dirRoot: String? = nil,
                   digestRecords: Bool = false,
                   forceFilename: String? = nil) -> String {
        let output = StringOutput()

        let cls: CDXJIndexer.Type
        if cdx11 { cls = CDX11Indexer.self }
        else if cdx09 { cls = CDX09Indexer.self }
        else { cls = CDXJIndexer.self }

        let path = fixturesPath(filename)
        let indexer = cls.init(
            output: output,
            inputs: [path] as [Any],
            postAppend: postAppend,
            sort: sort,
            filename: forceFilename,
            fields: fields,
            replaceFields: replaceFields,
            records: records,
            dirRoot: dirRoot,
            digestRecords: digestRecords
        )
        indexer.processAll()
        return output.value
    }

    // MARK: - SURT Tests

    func testSURT() {
        XCTAssertEqual(SURT.surt("http://example.com/"), "com,example)/")
        XCTAssertEqual(SURT.surt("http://example.com/path"), "com,example)/path")
        XCTAssertEqual(SURT.surt("https://httpbin.org/post"), "org,httpbin)/post")
        XCTAssertEqual(SURT.surt("https://img1.zoubanio.com/icon/u3927203-87.jpg"),
                       "com,zoubanio,img1)/icon/u3927203-87.jpg")
    }

    func testISODateTimestamp() {
        XCTAssertEqual(isoDateToTimestamp("2017-03-06T04:02:06Z"), "20170306040206")
        XCTAssertEqual(isoDateToTimestamp("2014-06-10T00:08:59Z"), "20140610000859")
    }

    // MARK: - WARCIterator Tests

    func testWARCIteratorBasic() throws {
        let path = fixturesPath("example.warc.gz")
        let iter = try WARCIterator(path: path)
        var records: [WARCRecord] = []
        for record in iter { records.append(record) }
        // example.warc.gz: warcinfo, response, request, revisit, request (warcinfo may be one or two)
        XCTAssertGreaterThanOrEqual(records.count, 5)
    }

    // MARK: - CDXJ Tests (matching Python expected output)

    func testWARCCDXJ() {
        let res = indexFile("example.warc.gz")
        let exp = """
            com,example)/ 20170306040206 {"url": "http://example.com/", "mime": "text/html", "status": "200", "digest": "sha1:G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK", "length": "1242", "offset": "784", "filename": "example.warc.gz"}
            com,example)/ 20170306040348 {"url": "http://example.com/", "mime": "warc/revisit", "status": "200", "digest": "sha1:G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK", "length": "585", "offset": "2635", "filename": "example.warc.gz"}

            """.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n") + "\n"
        XCTAssertEqual(res, exp)
    }

    func testWARCCDX11() {
        let res = indexFile("example.warc.gz", cdx11: true)
        let exp = " CDX N b a m s k r M S V g\ncom,example)/ 20170306040206 http://example.com/ text/html 200 G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK - - 1242 784 example.warc.gz\ncom,example)/ 20170306040348 http://example.com/ warc/revisit 200 G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK - - 585 2635 example.warc.gz\n"
        XCTAssertEqual(res, exp)
    }

    func testWARCCDX09() {
        let res = indexFile("example.warc.gz", cdx09: true)
        let exp = " CDX N b a m s k r V g\ncom,example)/ 20170306040206 http://example.com/ text/html 200 G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK - 784 example.warc.gz\ncom,example)/ 20170306040348 http://example.com/ warc/revisit 200 G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK - 2635 example.warc.gz\n"
        XCTAssertEqual(res, exp)
    }

    func testARCIterator() throws {
        let path = fixturesPath("example.arc")
        // First check if file is detected as gzip
        print("ARC file path: \(path)")
        print("Is gzipped: \(isGzippedFile(at: path))")

        // Read first bytes
        let fh = FileHandle(forReadingAtPath: path)!
        let first10 = fh.readData(ofLength: 10)
        let firstStr = String(data: first10, encoding: .ascii) ?? ""
        print("First 10 bytes: '\(firstStr)'")
        print("hasPrefix filedesc: \(firstStr.hasPrefix("filedesc:"))")
        print("hasPrefix WARC/: \(firstStr.hasPrefix("WARC/"))")
        print("contains ://: \(firstStr.contains("://"))")
        print("Detection: isARC = \(firstStr.hasPrefix("filedesc:") || (!firstStr.hasPrefix("WARC/") && firstStr.contains("://")))")
        fh.closeFile()

        let iter = try WARCIterator(path: path)
        var records: [WARCRecord] = []
        var count = 0
        while let record = iter.next() {
            count += 1
            records.append(record)
            print("ARC record \(count): type=\(record.recType) url=\(record.recHeaders.get("WARC-Target-URI") ?? "-")")
            if count > 10 { break } // Safety
        }
        print("Total ARC records: \(records.count)")
        XCTAssertGreaterThanOrEqual(records.count, 1, "Should parse at least 1 ARC record")
    }

    func testARCCDXJ() {
        let res = indexFile("example.arc")
        print("ARC output: '\(res)'")
        let lines = res.split(separator: "\n")
        XCTAssertGreaterThanOrEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("com,example)/"))
        XCTAssertTrue(res.contains("\"status\": \"200\""))
    }

    func testWARCSorted() {
        let res = indexFile("cc.warc.gz", sort: true)
        print("Sorted output: \(res)")
        let lines = res.split(separator: "\n")
        XCTAssertGreaterThanOrEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("org,commoncrawl)/"))
    }

    func testPostQueryAppend() {
        let res = indexFile("post-test.warc.gz", postAppend: true)
        print("POST output:\n\(res)")
        let lines = res.split(separator: "\n")
        XCTAssertGreaterThanOrEqual(lines.count, 3)
        XCTAssertTrue(res.contains("__wb_method="))
        XCTAssertTrue(res.contains("foo=bar"))
    }

    func testWARCCDXJWithRecordDigests() {
        let res = indexFile("example.warc.gz", postAppend: true, digestRecords: true)
        print("Digest output:\n\(res)")
        XCTAssertTrue(res.contains("\"recordDigest\": \"sha256:"))
    }

    func testWARCRequestOnly() {
        let res = indexFile("example.warc.gz", fields: "method", records: "request")
        print("Request only:\n\(res)")
        let lines = res.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(res.contains("\"method\": \"GET\""))
    }

    func testWARCAllRecords() {
        let res = indexFile("example.warc.gz", records: "all")
        print("All records:\n\(res)")
        let lines = res.split(separator: "\n")
        XCTAssertEqual(lines.count, 6) // warcinfo x2, response, request, revisit, request
    }

    // MARK: - POST Query Extraction Tests

    func testPostExtractFormURLEncoded() {
        let postData = Data("foo=bar&dir=%2Fbaz".utf8)
        let (query, appendStr) = PostQueryExtractor.appendMethodQuery(
            method: "POST",
            contentType: "application/x-www-form-urlencoded",
            contentLength: String(postData.count),
            stream: postData,
            url: "http://example.com/"
        )
        XCTAssertEqual(query, "foo=bar&dir=/baz")
        XCTAssertEqual("http://example.com/" + appendStr,
                       "http://example.com/?__wb_method=POST&foo=bar&dir=/baz")
    }

    func testPostExtractJSON() {
        let postData = Data(#"{"a": "b", "c": {"a": 2}, "d": "e"}"#.utf8)
        let (query, _) = PostQueryExtractor.appendMethodQuery(
            method: "POST",
            contentType: "application/json",
            contentLength: String(postData.count),
            stream: postData,
            url: "http://example.com/"
        )
        XCTAssertEqual(query, "a=b&a.2_=2&d=e")
    }

    func testPostExtractBinary() {
        let postData = Data("foo=bar&dir=%2Fbaz".utf8)
        let (_, appendStr) = PostQueryExtractor.appendMethodQuery(
            method: "POST",
            contentType: "application/octet-stream",
            contentLength: String(postData.count),
            stream: postData,
            url: "http://example.com/"
        )
        XCTAssertTrue(appendStr.contains("__wb_post_data="))
    }

    func testOptionsMethod() {
        let (_, appendStr) = PostQueryExtractor.appendMethodQuery(
            method: "OPTIONS",
            contentType: "",
            contentLength: "0",
            stream: Data(),
            url: "http://example.com/"
        )
        XCTAssertEqual("http://example.com/" + appendStr, "http://example.com/?__wb_method=OPTIONS")
    }

    // MARK: - Multipart Binary File Parts (G1 backport)

    private func makeMultipartBody(boundary: String, parts: [(headers: String, body: Data)]) -> Data {
        var body = Data()
        for part in parts {
            body.append(Data("--\(boundary)\r\n\(part.headers)\r\n\r\n".utf8))
            body.append(part.body)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }

    private func multipartQuery(_ body: Data, boundary: String) -> String {
        PostQueryExtractor.queryExtract(
            mime: "multipart/form-data; boundary=\(boundary)",
            length: String(body.count),
            data: body,
            url: "http://example.com/"
        )
    }

    /// Upstream test_post_extract_binary_multipart_data, verbatim body:
    /// a file part (filename="blob") holding byte 0x9C (invalid UTF-8)
    /// must percent-encode to %9C, with the ts text part preserved.
    func testPostExtractBinaryMultipartData() {
        var body = Data()
        body.append(Data("------WebKitFormBoundaryXcDvJJ9bNZr1ZUTB\r\nContent-Disposition: form-data;name=\"ts\"\r\n\r\n1761714108199\r\n------WebKitFormBoundaryXcDvJJ9bNZr1ZUTB\r\nContent-Disposition: form-data; name=\"post_0\"; filename=\"blob\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(0x9C)
        body.append(Data("\r\n------WebKitFormBoundaryXcDvJJ9bNZr1ZUTB--\r\n".utf8))

        let (query, appendStr) = PostQueryExtractor.appendMethodQuery(
            method: "POST",
            contentType: "multipart/form-data; boundary=----WebKitFormBoundaryXcDvJJ9bNZr1ZUTB",
            contentLength: String(body.count),
            stream: body,
            url: "http://example.com/"
        )
        XCTAssertEqual(query, "ts=1761714108199&post_0=%9C")
        XCTAssertEqual("http://example.com/" + appendStr,
                       "http://example.com/?__wb_method=POST&ts=1761714108199&post_0=%9C")
    }

    /// Byte-range parity vs Python urllib.parse.quote_plus on bytes:
    /// hardcoded unescaped set = A-Z a-z 0-9 and - _ . ~ ; space -> '+';
    /// every other byte -> %XX uppercase.
    func testPercentEncodeBytesMatchesPythonQuotePlusSweep() {
        let unescaped: Set<UInt8> = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~".utf8)
        var expected = ""
        for value in 0...255 {
            let byte = UInt8(value)
            if byte == 0x20 {
                expected.append("+")
            } else if unescaped.contains(byte) {
                expected.append(Character(UnicodeScalar(byte)))
            } else {
                expected.append(String(format: "%%%02X", byte))
            }
        }
        XCTAssertEqual(PostQueryExtractor.percentEncodeBytes(Data((0...255).map { UInt8($0) })), expected)
    }

    /// Owner decision (b): a non-file part with invalid UTF-8 keeps the
    /// fbbf1e8 per-part base64 fallback (upstream HEAD raises instead).
    func testPostExtractNonFileInvalidUTF8Fallback() {
        let body = makeMultipartBody(boundary: "B", parts: [
            (headers: "Content-Disposition: form-data; name=\"bad\"", body: Data([0x9C])),
        ])
        XCTAssertEqual(multipartQuery(body, boundary: "B"),
                       "bad=__wb_post_data%3DnA%3D%3D")

        // Per-part, not whole-body: a valid sibling part still encodes.
        let mixed = makeMultipartBody(boundary: "B", parts: [
            (headers: "Content-Disposition: form-data; name=\"ok\"", body: Data("yes".utf8)),
            (headers: "Content-Disposition: form-data; name=\"bad\"", body: Data([0x9C])),
        ])
        XCTAssertEqual(multipartQuery(mixed, boundary: "B"),
                       "ok=yes&bad=__wb_post_data%3DnA%3D%3D")
    }

    /// filename="" is falsy in Python terms: treated as a non-file part.
    func testPostExtractEmptyFilenameIsNonFile() {
        let binary = makeMultipartBody(boundary: "B", parts: [
            (headers: "Content-Disposition: form-data; name=\"field\"; filename=\"\"",
             body: Data([0x9C])),
        ])
        XCTAssertEqual(multipartQuery(binary, boundary: "B"),
                       "field=__wb_post_data%3DnA%3D%3D")

        let text = makeMultipartBody(boundary: "B", parts: [
            (headers: "Content-Disposition: form-data; name=\"field\"; filename=\"\"",
             body: Data("hello world".utf8)),
        ])
        XCTAssertEqual(multipartQuery(text, boundary: "B"), "field=hello+world")
    }

    func testPostExtractMultipartNoBoundaryFallback() {
        let postData = Data("foo=bar&dir=%2Fbaz".utf8)
        let query = PostQueryExtractor.queryExtract(
            mime: "multipart/form-data",
            length: String(postData.count),
            data: postData,
            url: "http://example.com/"
        )
        XCTAssertEqual(query, "__wb_post_data=Zm9vPWJhciZkaXI9JTJGYmF6")
    }

    /// Parser rewrite: content whitespace is kept (only framing CRLF is
    /// stripped), so leading/trailing spaces percent-encode to '+'.
    func testPostExtractMultipartTextPartPreservesWhitespace() {
        let body = makeMultipartBody(boundary: "B", parts: [
            (headers: "Content-Disposition: form-data; name=\"field\"",
             body: Data(" hello ".utf8)),
        ])
        XCTAssertEqual(multipartQuery(body, boundary: "B"), "field=+hello+")
    }

    /// LF-only bodies keep the old \n\n header-separator fallback.
    func testPostExtractMultipartLFOnlyFallback() {
        let body = Data("--B\nContent-Disposition: form-data; name=\"a\"\n\nvalue\n--B--\n".utf8)
        XCTAssertEqual(multipartQuery(body, boundary: "B"), "a=value")
    }

    /// filename="..." contains the substring name=" — params are parsed
    /// by key, so param order cannot swap name and filename.
    func testMultipartFilenameParamBeforeNameParam() {
        let body = makeMultipartBody(boundary: "B", parts: [
            (headers: "Content-Disposition: form-data; filename=\"blob\"; name=\"post_0\"",
             body: Data([0x9C])),
        ])
        XCTAssertEqual(multipartQuery(body, boundary: "B"), "post_0=%9C")
    }

    /// Regression lock: post-test.warc.gz keys (form-urlencoded path,
    /// untouched by the multipart rewrite) stay byte-identical.
    func testPostTestFixtureKeysUnchanged() {
        let res = indexFile("post-test.warc.gz", postAppend: true)
        XCTAssertTrue(res.contains("org,httpbin)/post?__wb_method=post&foo=bar&test=abc"))
        XCTAssertTrue(res.contains("org,httpbin)/post?__wb_method=post&a=1&b=[]&c=3"))
        XCTAssertTrue(res.contains("org,httpbin)/post?__wb_method=post&data=^&foo=bar"))
    }

    /// Regression lock: post-test-more.warc multipart file parts encode
    /// via quote_plus-on-bytes. Intentional diff vs the old String parser:
    /// space is '+' (Python quote_plus), not '%20'.
    func testPostTestMoreMultipartFixtureKeys() {
        let res = indexFile("post-test-more.warc", postAppend: true)
        print("post-test-more output:\n\(res)")
        XCTAssertTrue(res.contains(
            "\"requestBody\": \"test=some+data&another=more%5Edata\""))
        // SURT layer (pre-existing, unchanged): URLComponents decodes
        // %5E to '^' in the key; the query itself keeps quote_plus form.
        XCTAssertTrue(res.contains(
            "org,httpbin)/post?__wb_method=post&another=more^data&test=some+data"))
        XCTAssertFalse(res.contains("some%20data"))
    }

    /// SURT interaction verified unchanged (SURT.swift untouched by G1):
    /// URLComponents.query is nil for a lone %9C (percent-decoding is not
    /// valid UTF-8), so the query drops out of the SURT key entirely.
    /// Pre-existing Foundation behavior — pin it, do not "fix" it here.
    func testSURTWithInvalidUTF8PercentEncodingDropsQuery() {
        XCTAssertEqual(
            SURT.surt("http://example.com/?__wb_method=POST&ts=1761714108199&post_0=%9C"),
            "com,example)/")
    }
}
