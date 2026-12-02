import SwiftSyntax

/// A contiguous region of Swift source code.
public struct Region: Equatable, Sendable {
    /// The location describing the start of the region. All locations that are less than this value
    /// (earlier in the source file) are not contained in this region.
    public let start: Location
    /// The location describing the end of the region. All locations that are greater than this value
    /// (later in the source file) are not contained in this region.
    public let end: Location
    /// All SwiftLint rule identifiers that are disabled in this region.
    public let disabledRuleIdentifiers: Set<RuleIdentifier>

    /// Creates a Region by setting explicit values for all its properties.
    ///
    /// - parameter start:                   The region's starting location.
    /// - parameter end:                     The region's ending location.
    /// - parameter disabledRuleIdentifiers: All SwiftLint rule identifiers that are disabled in this region.
    public init(start: Location, end: Location, disabledRuleIdentifiers: Set<RuleIdentifier>) {
        self.start = start
        self.end = end
        self.disabledRuleIdentifiers = disabledRuleIdentifiers
    }

    /// Whether the specific location is contained in this region.
    ///
    /// - parameter location: The location to check for containment.
    ///
    /// - returns: True if the specific location is contained in this region.
    public func contains(_ location: Location) -> Bool {
        start <= location && end >= location
    }

    /// Whether the specified rule is enabled in this region.
    ///
    /// - parameter rule: The rule whose status should be determined.
    ///
    /// - returns: True if the specified rule is enabled in this region.
    public func isRuleEnabled(_ rule: some Rule) -> Bool {
        !isRuleDisabled(rule)
    }

    /// Whether the specified rule is disabled in this region.
    ///
    /// - parameter rule: The rule whose status should be determined.
    ///
    /// - note: For CustomRules, this will only return true if the `custom_rules` identifier
    ///         is used with the `swiftlint` disable command, but this method is never
    ///         called for CustomRules.
    ///
    /// - returns: True if the specified rule is disabled in this region.
    public func isRuleDisabled(_ rule: some Rule) -> Bool {
        areRulesDisabled(ruleIDs: type(of: rule).description.allIdentifiers)
    }

    /// Whether the given rules are disabled in this region.
    ///
    /// - parameter ruleIDs: A list of rule IDs. Typically all identifiers of a single rule.
    ///
    /// - returns: True if the specified rules are disabled in this region.
    public func areRulesDisabled(ruleIDs: [String]) -> Bool {
        if disabledRuleIdentifiers.contains(.all) {
            return true
        }
        let regionIdentifiers = Set(disabledRuleIdentifiers.map(\.stringRepresentation))
        return !regionIdentifiers.isDisjoint(with: ruleIDs)
    }

    /// Returns the deprecated rule aliases that are disabling the specified rule in this region.
    /// Returns the empty set if the rule isn't disabled in this region.
    ///
    /// - parameter rule: The rule to check.
    ///
    /// - returns: Deprecated rule aliases.
    public func deprecatedAliasesDisabling(rule: some Rule) -> Set<String> {
        let identifiers = type(of: rule).description.deprecatedAliases
        return Set(disabledRuleIdentifiers.map(\.stringRepresentation)).intersection(identifiers)
    }

    /// Converts this `Region` to a SwiftSyntax `SourceRange`.
    ///
    /// - parameter locationConverter: The SwiftSyntax location converter to use.
    ///
    /// - returns: The `SourceRange` if one was produced.
    func toSourceRange(locationConverter: SourceLocationConverter, sourceLines: [String]? = nil) -> SourceRange? {
        guard let startLine = start.line, let endLine = end.line else {
            return nil
        }

        let sourceLines = sourceLines ?? locationConverter.sourceLines
        guard let startPosition = sourcePosition(
            line: startLine, character: start.character, isStart: true,
            sourceLines: sourceLines, locationConverter: locationConverter
        ), let endPosition = sourcePosition(
            line: endLine, character: end.character, isStart: false,
            sourceLines: sourceLines, locationConverter: locationConverter
        ), startPosition <= endPosition else { return nil }
        let startLocation = locationConverter.location(for: startPosition)
        let endLocation = locationConverter.location(for: endPosition)
        return SourceRange(start: startLocation, end: endLocation)
    }

    private func sourcePosition(
        line: Int,
        character: Int?,
        isStart: Bool,
        sourceLines: [String],
        locationConverter: SourceLocationConverter
    ) -> AbsolutePosition? {
        if line <= 0 {
            return isStart ? locationConverter.position(ofLine: 1, column: 1) : nil
        }
        if line > sourceLines.count {
            return isStart ? nil : locationConverter.position(ofLine: line, column: 1)
        }
        if !isStart, (character ?? 0) <= 0 {
            let lineStart = locationConverter.position(ofLine: line, column: 1)
            guard lineStart.utf8Offset > 0 else { return nil }
            return AbsolutePosition(utf8Offset: lineStart.utf8Offset - 1)
        }
        let target = character.map { $0 > 1 ? $0 - 1 : 0 } ?? 0
        var utf16Offset = 0
        var utf8Offset = 0
        for scalar in sourceLines[line - 1].unicodeScalars {
            let value = scalar.value
            let utf16Length = value > 0xFFFF ? 2 : 1
            let utf8Length: Int
            switch value {
            case ...0x7F:
                utf8Length = 1
            case ...0x7FF:
                utf8Length = 2
            case ...0xFFFF:
                utf8Length = 3
            default:
                utf8Length = 4
            }
            if target < utf16Offset + utf16Length {
                if isStart, target > utf16Offset {
                    utf8Offset += utf8Length
                }
                return locationConverter.position(ofLine: line, column: utf8Offset + 1)
            }
            utf16Offset += utf16Length
            utf8Offset += utf8Length
        }
        if isStart {
            if line < sourceLines.count {
                return locationConverter.position(ofLine: line + 1, column: 1)
            }
            guard target == utf16Offset else { return nil }
        }
        return locationConverter.position(ofLine: line, column: utf8Offset + 1)
    }
}
