import Foundation
import SourceKittenFramework

public func regex(_ pattern: String,
                  options: NSRegularExpression.Options? = nil) -> NSRegularExpression {
    // all patterns used for regular expressions in SwiftLint are string literals which have been
    // confirmed to work, so it's ok to force-try here.

    let options = options ?? [.anchorsMatchLines, .dotMatchesLineSeparators]
    // swiftlint:disable:next force_try
    return try! .cached(pattern: pattern, options: options)
}

extension SwiftLintFile {
    public func regions(restrictingRuleIdentifiers: Set<RuleIdentifier>? = nil) -> [Region] {
        regions(restrictingRuleIdentifiers: restrictingRuleIdentifiers, includingMaskedDisables: false)
    }

    // Accounting must retain a written disable across temporary enables, but actual
    // suppression still uses the ordinary effective regions.
    package func regions(
        restrictingRuleIdentifiers: Set<RuleIdentifier>? = nil,
        includingMaskedDisables: Bool
    ) -> [Region] {
        let events = regionCommandEvents(restrictingRuleIdentifiers: restrictingRuleIdentifiers)

        var baseDisabled = Set<RuleIdentifier>()
        var scoped = [RuleIdentifier: [Int: Command.Action]]()
        var regions = [Region]()
        var index = 0
        while index < events.count {
            let start = events[index].location
            repeat {
                let event = events[index]
                event.apply(
                    baseDisabled: &baseDisabled, scoped: &scoped, includingMaskedDisables: includingMaskedDisables
                )
                index += 1
            } while index < events.count && events[index].location == start

            var disabled = baseDisabled
            for (identifier, actions) in scoped {
                // Written order resolves opposing commands targeting the same line and identifier.
                guard let action = actions.max(by: { $0.key < $1.key })?.value else { continue }
                switch action {
                case .disable: disabled.insert(identifier)
                case .enable: disabled.remove(identifier)
                case .invalid: break
                }
            }
            let end = endOf(before: index < events.count ? events[index].location : nil)
            if start <= end {
                regions.append(Region(start: start, end: end, disabledRuleIdentifiers: disabled))
            }
        }
        return regions
    }

    private func regionCommandEvents(
        restrictingRuleIdentifiers: Set<RuleIdentifier>?
    ) -> [RegionCommandEvent] {
        var events = [RegionCommandEvent]()
        for (order, command) in commands.enumerated() {
            if let restrictingRuleIdentifiers,
               !command.ruleIdentifiers.contains(where: restrictingRuleIdentifiers.contains) {
                continue
            }
            let identifiers = command.ruleIdentifiers
            let event: RegionCommandEvent.Kind = .base(command.action)
            switch command.modifier {
            case nil:
                events.append(RegionCommandEvent(
                    location: Location(file: path, line: command.line, character: command.range?.upperBound),
                    identifiers: identifiers, kind: event, order: order
                ))
            case .previous, .this, .next:
                let offset: Int
                switch command.modifier {
                case .previous: offset = -1
                case .next: offset = 1
                default: offset = 0
                }
                let line = command.line + offset
                events.append(RegionCommandEvent(
                    location: Location(file: path, line: line), identifiers: identifiers,
                    kind: .begin(command.action), order: order
                ))
                events.append(RegionCommandEvent(
                    location: Location(file: path, line: line, character: .max), identifiers: identifiers,
                    kind: .end, order: order
                ))
            case .invalid:
                continue
            }
        }
        events.sort {
            $0.location == $1.location ? $0.order < $1.order : $0.location < $1.location
        }

        return events
    }

    public func commands(in range: NSRange? = nil) -> [Command] {
        guard let range else {
            return commands
                .flatMap { $0.expand() }
        }

        let rangeStart = Location(file: self, characterOffset: range.location)
        let rangeEnd = Location(file: self, characterOffset: NSMaxRange(range))
        return commands
            .filter { command in
                let commandLocation = Location(file: path, line: command.line, character: command.range?.upperBound)
                return rangeStart <= commandLocation && commandLocation <= rangeEnd
            }
            .flatMap { $0.expand() }
    }

    private func endOf(before location: Location?) -> Location {
        guard let location, let line = location.line else {
            return Location(file: path, line: .max, character: .max)
        }
        let nextLine: Int
        let nextCharacter: Int?
        if let nextCommandCharacter = location.character {
            nextLine = line
            if nextCommandCharacter > 0 {
                nextCharacter = nextCommandCharacter - 1
            } else {
                nextCharacter = nil
            }
        } else {
            nextLine = max(line - 1, 0)
            nextCharacter = .max
        }
        return Location(file: path, line: nextLine, character: nextCharacter)
    }

    public func match(pattern: String, with syntaxKinds: [SyntaxKind], range: NSRange? = nil) -> [NSRange] {
        match(pattern: pattern, range: range)
            .filter { $0.1 == syntaxKinds }
            .map(\.0)
    }

    public func match(pattern: String, range: NSRange? = nil, captureGroup: Int = 0) -> [(NSRange, [SyntaxKind])] {
        let contents = stringView
        let range = range ?? contents.range
        let syntax = syntaxMap
        return regex(pattern).matches(in: contents, options: [], range: range).compactMap { match in
            let matchByteRange = contents.NSRangeToByteRange(
                start: match.range.location, length: match.range.length)
            return matchByteRange.map { (match.range(at: captureGroup), syntax.tokens(inByteRange: $0).kinds) }
        }
    }

    /**
     This function returns only matches that are not contained in a syntax kind
     specified.

     - parameter pattern: regex pattern to be matched inside file.
     - parameter excludingSyntaxKinds: syntax kinds the matches to be filtered
     when inside them.

     - returns: An array of [NSRange] objects consisting of regex matches inside
     file contents.
     */
    public func match(pattern: String,
                      excludingSyntaxKinds syntaxKinds: Set<SyntaxKind>,
                      range: NSRange? = nil,
                      captureGroup: Int = 0) -> [NSRange] {
        match(pattern: pattern, range: range, captureGroup: captureGroup)
            .filter { syntaxKinds.isDisjoint(with: $0.1) }
            .map(\.0)
    }

    public func append(_ string: String) {
        guard string.isNotEmpty else {
            return
        }
        defer { invalidateCache() }
        file.contents += string
        if isVirtual {
            return
        }
        guard let stringData = string.data(using: .utf8) else {
            queuedFatalError("can't encode '\(string)' with UTF8")
        }
        guard let path, let fileHandle = FileHandle(forWritingAtPath: path.filepath) else {
            queuedFatalError("can't write to path '\(String(describing: path))'")
        }
        _ = fileHandle.seekToEndOfFile()
        fileHandle.write(stringData)
        fileHandle.closeFile()
    }

    public func write<S: StringProtocol>(_ string: S) {
        guard string != contents else {
            return
        }
        defer { invalidateCache() }
        file.contents = String(string)
        if isVirtual {
            return
        }
        guard let path else {
            queuedFatalError("file needs a path to call write(_:)")
        }
        guard let stringData = String(string).data(using: .utf8) else {
            queuedFatalError("can't encode '\(string)' with UTF8")
        }
        do {
            try stringData.write(to: path, options: .atomic)
        } catch {
            queuedFatalError("can't write file to \(path)")
        }
    }

    public func ruleEnabled(violatingRanges: [NSRange], for rule: some Rule) -> [NSRange] {
        let fileRegions = regions()
        if fileRegions.isEmpty {
            return violatingRanges
        }
        return violatingRanges.filter { range in
            let region = fileRegions.first {
                $0.contains(Location(file: self, characterOffset: range.location))
            }
            return region?.isRuleEnabled(rule) ?? true
        }
    }

    public func ruleEnabled(violatingRange: NSRange, for rule: some Rule) -> NSRange? {
        ruleEnabled(violatingRanges: [violatingRange], for: rule).first
    }

    public func contents(for token: SwiftLintSyntaxToken) -> String? {
        stringView.substringWithByteRange(token.range)
    }
}

private struct RegionCommandEvent {
    enum Kind {
        case base(Command.Action)
        case begin(Command.Action)
        case end
    }

    let location: Location
    let identifiers: Set<RuleIdentifier>
    let kind: Kind
    let order: Int

    func apply(
        baseDisabled: inout Set<RuleIdentifier>,
        scoped: inout [RuleIdentifier: [Int: Command.Action]],
        includingMaskedDisables: Bool
    ) {
        switch kind {
        case .base(let action):
            switch action {
            case .disable: baseDisabled.formUnion(identifiers)
            case .enable: baseDisabled.subtract(identifiers)
            case .invalid: break
            }
        case .begin(let action):
            if !includingMaskedDisables || action != .enable {
                for identifier in identifiers {
                    scoped[identifier, default: [:]][order] = action
                }
            }
        case .end:
            for identifier in identifiers {
                scoped[identifier]?[order] = nil
                if scoped[identifier]?.isEmpty == true {
                    scoped[identifier] = nil
                }
            }
        }
    }
}
