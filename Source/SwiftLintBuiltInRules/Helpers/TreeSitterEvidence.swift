import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Declarative, project-provided results from an explicitly run validator; this type never executes code.
struct TreeSitterEvidence: Decodable {
    struct Entry: Decodable {
        let queryBase64: String
        let outcome: String
        let errorOffset: Int?
    }

    enum Result: Equatable {
        case valid
        case invalidNode(Int)
        case invalidField(Int)
        case unverified
    }

    let schemaVersion: Int
    let grammar: String
    let grammarRevision: String
    let runtimeRevision: String
    let grammarABI: Int
    let entries: [Entry]

    func result(
        for query: Data,
        grammar expectedGrammar: String,
        grammarRevision expectedGrammarRevision: String,
        runtimeRevision expectedRuntimeRevision: String,
        abi expectedABI: Int
    ) -> Result {
        guard schemaVersion == 1, grammar == expectedGrammar, grammarRevision == expectedGrammarRevision,
              runtimeRevision == expectedRuntimeRevision, grammarABI == expectedABI,
              String(bytes: query, encoding: .utf8) != nil else { return .unverified }
        let matches = entries.filter { Data(base64Encoded: $0.queryBase64) == query }
        guard matches.count == 1, let entry = matches.first else { return .unverified }
        if entry.outcome == "valid", entry.errorOffset == nil {
            return .valid
        }
        guard let offset = entry.errorOffset, offset >= 0, offset < query.count,
              query[query.startIndex + offset] & 0xC0 != 0x80 else { return .unverified }
        switch entry.outcome {
        case "node_type": return .invalidNode(offset)
        case "field": return .invalidField(offset)
        default: return .unverified
        }
    }
}

/// Maps UTF-8 bytes in a single Swift string segment back to source-byte offsets.
struct TreeSitterLiteralBytes: Equatable {
    let data: Data
    let sourceOffsets: [Int]

    // The escape cases belong together so that each one retains the same source-offset mapping.
    // swiftlint:disable:next cyclomatic_complexity
    init?(_ source: String, rawPounds: Int) {
        let bytes = Array(source.utf8)
        var decoded: [UInt8] = []
        var positions: [Int] = []
        var index = 0
        func append(_ value: [UInt8], at offset: Int) {
            decoded.append(contentsOf: value)
            positions.append(contentsOf: repeatElement(offset, count: value.count))
        }
        while index < bytes.count {
            let start = index
            guard bytes[index] == 92 else {
                append([bytes[index]], at: index)
                index += 1
                continue
            }
            var marker = index + 1
            while marker < bytes.count, bytes[marker] == 35, marker - index <= rawPounds {
                marker += 1
            }
            guard marker - index - 1 == rawPounds else {
                append([bytes[index]], at: index)
                index += 1
                continue
            }
            guard marker < bytes.count else { return nil }
            switch bytes[marker] {
            case 48: append([0], at: start)
            case 110: append([10], at: start)
            case 114: append([13], at: start)
            case 116: append([9], at: start)
            case 34: append([34], at: start)
            case 39: append([39], at: start)
            case 92: append([92], at: start)
            case 117:
                guard marker + 1 < bytes.count, bytes[marker + 1] == 123,
                      let end = bytes[(marker + 2)...].firstIndex(of: 125), end > marker + 2,
                      let hex = String(bytes: bytes[(marker + 2)..<end], encoding: .utf8),
                      let code = UInt32(hex, radix: 16),
                      let scalar = Unicode.Scalar(code) else { return nil }
                append(Array(String(scalar).utf8), at: start)
                index = end + 1
                continue
            default:
                return nil
            }
            index = marker + 1
        }
        guard String(bytes: decoded, encoding: .utf8) != nil else { return nil }
        data = Data(decoded)
        sourceOffsets = positions
    }
}

/// Reads only a bounded regular file; a final symlink and non-regular files are rejected.
enum TreeSitterEvidenceFile {
    static let maximumBytes = 4 * 1024 * 1024

    static func read(from url: URL) -> Data? {
        #if canImport(Darwin) || canImport(Glibc)
        let descriptor = url.path.withCString { open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_size >= 0, metadata.st_size <= maximumBytes else { return nil }
        var result = Data()
        while true {
            do {
                guard let chunk = try handle.read(upToCount: min(64 * 1024, maximumBytes + 1 - result.count)),
                      !chunk.isEmpty else { return result }
                result.append(chunk)
                if result.count > maximumBytes {
                    return nil
                }
            } catch {
                return nil
            }
        }
        #else
        return nil
        #endif
    }
}
