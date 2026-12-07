import Foundation

/// Recognizes only complete alternations of simple named nodes with optional simple captures and without predicates.
enum TreeSitterDuplicateAlternatives {
    private struct Alternative: Hashable {
        let node: Data
        let capture: Data?
    }

    // The small parser keeps all acceptance checks together.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func firstDuplicateOffset(in data: Data) -> Int? {
        let bytes = Array(data)
        var index = 0
        func skipWhitespace() {
            while index < bytes.count, [9, 10, 13, 32].contains(bytes[index]) {
                index += 1
            }
        }
        func take(_ byte: UInt8) -> Bool {
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }
        skipWhitespace()
        guard take(91) else { return nil }  // [
        var seen = Set<Alternative>()
        var duplicate: Int?
        var count = 0
        while true {
            skipWhitespace()
            if take(93) {  // ]
                break
            }
            let start = index
            guard take(40), index < bytes.count else { return nil }  // (
            let nameStart = index
            let first = bytes[index]
            guard (65...90).contains(first) || (97...122).contains(first) || first == 95 else { return nil }
            index += 1
            while index < bytes.count {
                let byte = bytes[index]
                guard (65...90).contains(byte) || (97...122).contains(byte) ||
                    (48...57).contains(byte) || byte == 95 else { break }
                index += 1
            }
            let name = Data(bytes[nameStart..<index])
            guard take(41) else { return nil }  // )
            let afterNode = index
            skipWhitespace()
            var capture: Data?
            if index > afterNode, take(64) {  // @
                let captureStart = index
                guard index < bytes.count else { return nil }
                let first = bytes[index]
                guard (65...90).contains(first) || (97...122).contains(first) || first == 95 else { return nil }
                index += 1
                while index < bytes.count {
                    let byte = bytes[index]
                    guard (65...90).contains(byte) || (97...122).contains(byte) ||
                        (48...57).contains(byte) || byte == 95 else { break }
                    index += 1
                }
                capture = Data(bytes[captureStart..<index])
            }
            if !seen.insert(Alternative(node: name, capture: capture)).inserted, duplicate == nil {
                duplicate = start
            }
            count += 1
        }
        skipWhitespace()
        guard index == bytes.count, count >= 2 else { return nil }
        return duplicate
    }
}
