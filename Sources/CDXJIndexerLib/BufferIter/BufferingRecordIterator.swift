import Foundation

/// Buffer size for record content (64 KB)
public let BUFF_SIZE = 1024 * 64

/// Wraps a WARCIterator to buffer record content and track offsets/digests.
/// Yields records with bufferedStream, fileOffset, fileLength, and optionally recordDigest.
public struct BufferingRecordIterator: Sequence, IteratorProtocol {
    private let recordIter: WARCIterator
    private let postAppend: Bool
    private let computeDigest: Bool
    private let urlKeyFunc: ((String) -> String)?
    private var prevRecord: WARCRecord?
    private var started = false

    public init(
        recordIter: WARCIterator,
        postAppend: Bool = false,
        digestReader: FileHandle? = nil,
        urlKeyFunc: ((String) -> String)? = nil
    ) {
        self.recordIter = recordIter
        self.postAppend = postAppend
        self.computeDigest = digestReader != nil
        self.urlKeyFunc = urlKeyFunc
    }

    public mutating func next() -> WARCRecord? {
        while true {
            guard let record = recordIter.next() else {
                // Yield any remaining prev record
                if let prev = prevRecord {
                    prevRecord = nil
                    return prev
                }
                return nil
            }

            // Buffer the record's content
            bufferRecordContent(record)

            // Set file offset and length
            record.fileOffset = recordIter.getRecordOffset()
            record.fileLength = recordIter.getRecordLength()

            // Compute record digest if requested
            if computeDigest {
                record.recordDigest = "sha256:" + sha256Hex(
                    reading: recordIter.rawFileHandle,
                    offset: record.fileOffset,
                    length: record.fileLength
                )
            }

            // Check for request-response pairing
            let (req, resp) = concurReqResp(prevRecord, record)

            if req == nil || resp == nil {
                // No pair found
                if let prev = prevRecord {
                    prevRecord = record
                    return prev
                }
                prevRecord = record
                continue
            }

            // Found a pair
            joinReqResp(req: req!, resp: resp!, postAppend: postAppend, urlKeyFunc: urlKeyFunc)

            let yieldFirst = prevRecord
            prevRecord = nil

            // Need to yield both records. Yield the first one now.
            // Store the second to yield next time.
            if let first = yieldFirst {
                prevRecord = record
                return first
            }
            return record
        }
    }
}

/// Buffer a record's content data into its bufferedStream field.
func bufferRecordContent(_ record: WARCRecord) {
    record.bufferedStream = record.contentData ?? Data()
}

/// Detect consecutive request-response pairs by matching WARC-Target-URI and WARC-Concurrent-To.
func concurReqResp(_ rec1: WARCRecord?, _ rec2: WARCRecord?) -> (WARCRecord?, WARCRecord?) {
    guard let r1 = rec1, let r2 = rec2 else { return (nil, nil) }

    // Must have same target URI
    guard r1.recHeaders.get("WARC-Target-URI") == r2.recHeaders.get("WARC-Target-URI") else {
        return (nil, nil)
    }

    // rec2's Concurrent-To must match rec1's Record-ID
    guard r2.recHeaders.get("WARC-Concurrent-To") == r1.recHeaders.get("WARC-Record-ID") else {
        return (nil, nil)
    }

    if r1.recType == "response" && r2.recType == "request" {
        return (r2, r1) // (request, response)
    } else if r1.recType == "request" && r2.recType == "response" {
        return (r1, r2) // (request, response)
    }

    return (nil, nil)
}

/// Join a request-response pair, optionally extracting POST query data.
func joinReqResp(req: WARCRecord, resp: WARCRecord, postAppend: Bool, urlKeyFunc: ((String) -> String)?) {
    guard req.httpHeaders != nil else { return }

    resp.req = req

    let method = req.httpHeaders?.protocol_?.uppercased() ?? ""

    if postAppend && (method == "POST" || method == "PUT") {
        let url = req.recHeaders.get("WARC-Target-URI") ?? ""
        let contentType = req.httpHeaders?.get("Content-Type")
        let contentLength = req.httpHeaders?.get("Content-Length")
        let stream = req.bufferedStream ?? Data()

        let (query, appendStr) = PostQueryExtractor.appendMethodQuery(
            method: method,
            contentType: contentType,
            contentLength: contentLength,
            stream: stream,
            url: url
        )

        resp.method = method
        resp.requestBody = query
        let modifiedURL = url + appendStr
        resp.urlkey = urlKeyFunc?(modifiedURL) ?? modifiedURL
        req.urlkey = resp.urlkey
    }
}
