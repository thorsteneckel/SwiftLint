/// Tracks completed captures along alternatives in the common Swift and ICU regex grammar.
struct RegexBackreferenceFlow {
    private struct Group {
        let start: Int
        let capture: Int?
        var branch = 0
    }

    private struct Capture {
        let name: String?
        let ancestors: [Int: Int]
        let group: Int
        var end: Int?
    }

    private enum Target {
        case number(Int)
        case name(String)
    }

    private struct Reference {
        let target: Target
        let offset: Int
        let ancestors: [Int: Int]
    }

    private let text: [Unicode.Scalar]
    private var offset = 0
    private var groups = [Group(start: -1, capture: nil)]
    private var captures = [Capture]()
    private var references = [Reference]()
    private var repeated = Set<Int>()

    init(_ pattern: String) {
        text = Array(pattern.unicodeScalars)
    }

    mutating func unreachableCaptures() -> [String] {
        while offset < text.count {
            let start = offset
            let scalar = text[offset]
            offset += 1
            guard scan(scalar, at: start) else { return [] }
        }
        guard groups.count == 1 else { return [] }
        return references.compactMap(unreachableCapture)
    }

    private mutating func scan(_ scalar: Unicode.Scalar, at start: Int) -> Bool {
        switch scalar {
        case "(": return openGroup(at: start)
        case ")": return closeGroup(at: start)
        case "[": return skipClass()
        case "\\": return readEscape(at: start)
        case "|": groups[groups.count - 1].branch += 1
        case "\n", "\r", "#", "{", "}": return false
        default: break
        }
        return true
    }

    private var path: [Int: Int] {
        Dictionary(uniqueKeysWithValues: groups.map { ($0.start, $0.branch) })
    }

    private mutating func openGroup(at start: Int) -> Bool {
        guard peek != "*" else { return false }  // Backtracking directives.
        var name: String?
        if consume("?") {
            if consume(":") {
                groups.append(Group(start: start, capture: nil))
                return true
            }
            guard consume("<"), let label = consumeName(), !captures.contains(where: { $0.name == label })
            else { return false }
            name = label
        }
        let index = captures.count
        captures.append(Capture(name: name, ancestors: path, group: start))
        groups.append(Group(start: start, capture: index))
        return true
    }

    private mutating func closeGroup(at start: Int) -> Bool {
        guard groups.count > 1, let group = groups.popLast() else { return false }
        if let index = group.capture {
            captures[index].end = start
        }
        if peek == "*" || peek == "+" {
            repeated.insert(group.start)
        }
        return true
    }

    private mutating func readEscape(at start: Int) -> Bool {
        guard let scalar = peek else { return false }
        offset += 1
        let target: Target
        switch scalar {
        case "1"..."9":
            guard peek.map({ !("0"..."9").contains($0) }) != false else { return false }
            target = .number(Int(scalar.value - Unicode.Scalar("0").value))
        case "k":
            guard consume("<"), let name = consumeName() else { return false }
            target = .name(name)
        default:
            return "\\.[](){}|+*?^$-dDsSwWbBtfnr".unicodeScalars.contains(scalar)
        }
        references.append(Reference(target: target, offset: start, ancestors: path))
        return true
    }

    private mutating func skipClass() -> Bool {
        // An early closing bracket can be a literal. Quoting and nested classes have separate grammars.
        if peek == "^" {
            offset += 1
        }
        guard peek != "]" else { return false }
        while let scalar = peek {
            offset += 1
            if scalar == "]" {
                return true
            }
            if scalar == "[" {
                return false
            }
            if scalar == "\\" {
                guard let escaped = peek, "\\[]-dDsSwW".unicodeScalars.contains(escaped) else { return false }
                offset += 1
            }
        }
        return false
    }

    private var peek: Unicode.Scalar? { offset < text.count ? text[offset] : nil }

    private mutating func consume(_ scalar: Unicode.Scalar) -> Bool {
        guard peek == scalar else { return false }
        offset += 1
        return true
    }

    private mutating func consumeName() -> String? {
        let start = offset
        while let scalar = peek, scalar.isASCII,
              scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "_" {
            offset += 1
        }
        guard offset > start, consume(">") else { return nil }
        return String(String.UnicodeScalarView(text[start..<offset - 1]))
    }

    private func unreachableCapture(_ reference: Reference) -> String? {
        let index: Int
        let label: String
        switch reference.target {
        case let .number(number):
            guard number <= captures.count else { return nil }
            index = number - 1
            label = String(number)
        case let .name(name):
            guard let found = captures.firstIndex(where: { $0.name == name }) else { return nil }
            index = found
            label = name
        }
        let capture = captures[index]
        guard let end = capture.end else { return nil }
        // A previous iteration may have set a capture even in a different alternative.
        let common = Set(capture.ancestors.keys).union([capture.group]).intersection(reference.ancestors.keys)
        guard common.isDisjoint(with: repeated) else { return nil }
        let differentBranch = capture.ancestors.contains { group, branch in
            reference.ancestors[group].map { $0 != branch } == true
        }
        return end >= reference.offset || differentBranch ? label : nil
    }
}
