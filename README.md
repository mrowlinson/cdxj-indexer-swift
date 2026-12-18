# cdxj-indexer-swift

A Swift port of [webrecorder/cdxj-indexer](https://github.com/webrecorder/cdxj-indexer) — a CLI tool that indexes WARC and ARC web archive files and outputs CDX/CDXJ index records.

This is a complete rewrite in Swift, packaged as both a library (`CDXJIndexerLib`) and a command-line tool (`cdxj-indexer`). No Python runtime or external dependencies beyond Swift are required.

## Installation

### Build from source

```bash
git clone https://github.com/mrowlinson/cdxj-indexer-swift.git
cd cdxj-indexer-swift
swift build -c release
# Binary at .build/release/cdxj-indexer
```

### As a Swift Package dependency

```swift
.package(url: "https://github.com/mrowlinson/cdxj-indexer-swift.git", from: "1.0.0")
```

## Usage

```
cdxj-indexer [options] <inputs>...
```

### Output Formats

```bash
# CDXJ (default) — JSON metadata per record
cdxj-indexer example.warc.gz

# CDX 1.1 — 11 space-delimited fields
cdxj-indexer --cdx11 example.warc.gz

# CDX 0.9 — 9 space-delimited fields
cdxj-indexer -9 example.warc.gz
```

### Options

| Flag | Description |
|------|-------------|
| `-o`, `--output` | Output file (default: stdout) |
| `-9` | CDX 0.9 format |
| `--cdx11` | CDX 1.1 format |
| `-f`, `--fields` | Additional fields (comma-separated) |
| `--replace-fields` | Replace default fields |
| `--records` | Record types (`all` or CSV, default: response,revisit,resource,metadata) |
| `--dir-root` | Root directory for relative paths |
| `-p`, `--post-append` | Append POST/PUT data as URL query |
| `-s`, `--sort` | Sort output by SURT key |
| `-c`, `--compress` | Gzip block compression output file |
| `-l`, `--lines` | Lines per compression block (default: 300) |
| `-d`, `--digest-records` | Compute SHA-256 record digests |

### Examples

```bash
# Index a WARC file
cdxj-indexer example.warc.gz

# Index with POST data extraction and sorting
cdxj-indexer -p -s post-test.warc.gz

# CDX 1.1 with record digests
cdxj-indexer --cdx11 -d example.warc.gz

# Index an ARC file
cdxj-indexer example.arc

# Index all files in a directory
cdxj-indexer /path/to/warcs/
```

### Sample Output

**CDXJ format:**
```
com,example)/ 20170306040206 {"url": "http://example.com/", "mime": "text/html", "status": "200", "digest": "sha1:G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK", "length": "1242", "offset": "784", "filename": "example.warc.gz"}
```

**CDX 1.1 format:**
```
 CDX N b a m s k r M S V g
com,example)/ 20170306040206 http://example.com/ text/html 200 G7HRM7BGOKSKMSXZAHMUQTTV53QOFSMK - - 1242 784 example.warc.gz
```

## Architecture

```
Sources/
├── CDXJIndexerLib/           # Library target
│   ├── WARC/                 # WARC/ARC parsing, multi-member gzip
│   ├── SURT/                 # SURT URL canonicalization
│   ├── PostQuery/            # POST/PUT query extraction
│   ├── BufferIter/           # Record buffering & request-response pairing
│   ├── Indexer/              # CDXJ, CDX11, CDX09 indexer hierarchy
│   ├── Writers/              # Sorting writer, compressed block writer
│   └── Utilities/            # SHA digests, ISO date conversion
└── cdxj-indexer/             # CLI executable target
```

## Dependencies

- [swift-argument-parser](https://github.com/apple/swift-argument-parser) (~1.3.0) — CLI parsing
- **zlib** (system C library) — multi-member gzip decompression
- **CryptoKit** (Apple framework) — SHA-256 and SHA-1 digests

No other external dependencies.

## Differences from the Python version

- **AMF parsing** (`application/x-amf` POST bodies) is not implemented — these are extremely niche Flash/ActionScript payloads. The extractor prints a warning and returns empty for this content type.
- Minor differences in ARC file offset/length tracking (1-2 byte variance).
- URL encoding of special characters in POST query parameters may differ slightly (e.g., `[]` vs `%5B%5D`).
- **Multipart non-file invalid-UTF-8 parts (decision b):** a non-file part whose bytes are not valid UTF-8 keeps the upstream `fbbf1e8` per-part base64 fallback (`name=__wb_post_data%3D<base64>`), deliberately diverging from current upstream HEAD, which raises and aborts. One malformed part must not abort indexing. `filename=""` is treated as a non-file part (Python falsy parity).
- **Multipart space encoding:** text/file values use Python `quote_plus` (space → `+`), not `%20`. Existing indexes built with the old String parser therefore change keys for multipart values containing spaces (e.g. `post-test-more.warc`: `test=some+data`, previously `some%20data`) and need reindexing.
- **SURT query fallback:** when a URL's percent-decoded query is not valid UTF-8 (e.g. a binary multipart part encoded as `%9C`), the SURT key now retains the percent-encoded query (lowercased and sorted, so `__wb_method=post` survives) instead of dropping the query entirely. Byte-level Python `surt` canonicalization is not implemented: when the decoded query is valid UTF-8, the previous decoded behavior is preserved (e.g. `%5E` appears as `^` in keys). Python-surt golden for the `%9C` vector is UNVERIFIED (the `surt` package was unavailable when the fix landed); tests assert the structural key.
- **Truncation risk (decision 5, unchanged):** Python truncates extracted POST queries to 4096 chars (`MAX_QUERY_LENGTH`); this port defines `PostQueryExtractor.truncate` but does not wire it into `queryExtract`. Multipart file parts now expand up to 3× raw size (`%XX` per byte), so a large upload produces a very long urlkey line until truncation is wired up.

## Running Tests

```bash
swift test
```

Tests use fixture files from the original Python project's test suite (`example.warc.gz`, `post-test.warc.gz`, `example.arc`, etc.) and verify output matches the Python tool.

## License

This project is a port of [webrecorder/cdxj-indexer](https://github.com/webrecorder/cdxj-indexer), which is licensed under the Apache License 2.0.
