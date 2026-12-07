import Foundation
import SourceKittenFramework
import SwiftLintCore

// swiftlint:disable file_length

package enum SQLKitFindingPolicy {
    package static let assemblyIdentifier = "sqlkit_external_assembly"
    package static let rawIdentifier = "sqlkit_external_raw"
    package static let optionKeys: Set<String> = ["external_source_usrs", "sql_sink_usrs"]
}

private let warnSourceKitFailedOnceImpl: Void = {
    Issue.genericWarning("SourceKit-based rules will be skipped because sourcekitd has failed.").print()
}()

private func warnSourceKitFailedOnce() {
    _ = warnSourceKitFailedOnceImpl
}

private struct LintResult {
    let violations: [StyleViolation]
    let ruleTime: (id: String, time: Double)?
    let deprecatedToValidIDPairs: [(String, String)]
}

private struct DisableOriginKey: Hashable, Sendable {
    let identifier: RuleIdentifier
    let line: Int
    let character: Int?
}

private struct DisableOrigin: Sendable {
    let line: Int
    let character: Int?
    let isPrevious: Bool
}

private func disableOrigins(in file: SwiftLintFile) -> [DisableOriginKey: DisableOrigin] {
    var origins: [DisableOriginKey: DisableOrigin] = [:]
    for command in file.commands where command.action == .disable {
        let line: Int
        switch command.modifier {
        case .previous: line = command.line - 1
        case .next: line = command.line + 1
        case nil, .this: line = command.line
        case .invalid: continue
        }
        let character = command.modifier == nil ? command.range?.upperBound : nil
        for identifier in command.ruleIdentifiers {
            let key = DisableOriginKey(identifier: identifier, line: line, character: character)
            if origins[key] == nil {
                origins[key] = DisableOrigin(line: command.line, character: command.range?.upperBound,
                                             isPrevious: command.modifier == .previous)
            }
        }
    }
    return origins
}

private struct DisableRegions {
    let accounting: [Region]
    let effective: [Region]
}

private extension Rule {
    func superfluousDisableCommandViolations(regions: DisableRegions,
                                             file: SwiftLintFile,
                                             origins: [DisableOriginKey: DisableOrigin],
                                             superfluousDisableCommandRule: SuperfluousDisableCommandRule?,
                                             allViolations: [StyleViolation]) -> [StyleViolation] {
        guard regions.accounting.isNotEmpty, let superfluousDisableCommandRule else {
            return []
        }

        let accountingRegions = regions.accounting.perIdentifierRegions
        let effectiveRegions = regions.effective

        let regionsDisablingSuperfluousDisableRule = effectiveRegions.perIdentifierRegions.filter { region in
            region.isRuleDisabled(superfluousDisableCommandRule)
        }

        var superfluousDisableCommandViolations = [StyleViolation]()
        for region in accountingRegions {
            if regionsDisablingSuperfluousDisableRule.contains(where: { $0.contains(region.start) }) {
                continue
            }
            guard let disabledRuleIdentifier = region.disabledRuleIdentifiers.first else {
                continue
            }
            if previousDisableIsSuppressed(
                for: disabledRuleIdentifier, at: region.start, in: file,
                suppressingRegions: regionsDisablingSuperfluousDisableRule, origins: origins
            ) {
                continue
            }
            guard !isEnabled(in: region, for: disabledRuleIdentifier.stringRepresentation) else {
                continue
            }
            var disableCommandValid = false
            for violation in allViolations where region.contains(violation.location) {
                let effectiveRegion = effectiveRegions.first { $0.contains(violation.location) }
                if let effectiveRegion,
                   effectiveRegion.disabledRuleIdentifiers.contains(disabledRuleIdentifier),
                   !isEnabled(in: effectiveRegion, for: disabledRuleIdentifier.stringRepresentation),
                   canBeDisabled(violation: violation, by: disabledRuleIdentifier) {
                    disableCommandValid = true
                    break
                }
            }
            if !disableCommandValid {
                let reason = superfluousDisableCommandRule.reason(
                    forRuleIdentifier: disabledRuleIdentifier.stringRepresentation
                )
                superfluousDisableCommandViolations.append(
                    StyleViolation(
                        ruleDescription: type(of: superfluousDisableCommandRule).description,
                        severity: superfluousDisableCommandRule.configuration.severity,
                        location: region.start,
                        reason: reason
                    )
                )
            }
        }
        return superfluousDisableCommandViolations
    }

    private func previousDisableIsSuppressed(
        for identifier: RuleIdentifier,
        at target: Location,
        in file: SwiftLintFile,
        suppressingRegions: [Region],
        origins: [DisableOriginKey: DisableOrigin]
    ) -> Bool {
        guard !suppressingRegions.isEmpty, let line = target.line,
              let origin = origins[DisableOriginKey(identifier: identifier, line: line, character: target.character)],
              origin.isPrevious else {
            return false
        }
        let source = Location(file: file.path, line: origin.line, character: origin.character)
        return suppressingRegions.contains { $0.contains(source) }
    }

    func shouldRun(onFile file: SwiftLintFile) -> Bool {
        // We shouldn't lint if the current Swift version is not supported by the rule
        guard SwiftVersion.current >= Self.description.minSwiftVersion else {
            return false
        }

        // Empty files shouldn't trigger violations if `shouldLintEmptyFiles` is `false`
        if file.isEmpty, !shouldLintEmptyFiles {
            return false
        }

        if requiresSourceKit {
            // If SourceKit is disabled, we skip running the rule and post a warning once.
            if Request.disableSourceKit {
                notifyRuleDisabledOnce()
                return false
            }
            // Only check `sourcekitdFailed` if the rule requires SourceKit. This avoids triggering SourceKit
            // initialization for effectively SourceKit-free rules.
            if file.sourcekitdFailed {
                warnSourceKitFailedOnce()
                return false
            }
            return true
        }
        return true
    }

    // As we need the configuration to get custom identifiers.
    // swiftlint:disable:next function_parameter_count
    func lint(file: SwiftLintFile,
              regions: [Region],
              origins: [DisableOriginKey: DisableOrigin],
              benchmark: Bool,
              storage: RuleStorage,
              superfluousDisableCommandRule: SuperfluousDisableCommandRule?,
              globalConfiguration: GlobalConfiguration,
              compilerArguments: [String]) -> LintResult {
        let ruleID = Self.identifier

        // Wrap entire lint process including shouldRun check in rule context
        return CurrentRule.$identifier.withValue(ruleID) {
            guard shouldRun(onFile: file) else {
                return LintResult(violations: [], ruleTime: nil, deprecatedToValidIDPairs: [])
            }

            return CurrentRule.$configuration.withValue(globalConfiguration) {
                performLint(
                    file: file,
                    ruleID: ruleID,
                    regions: regions,
                    origins: origins,
                    benchmark: benchmark,
                    storage: storage,
                    superfluousDisableCommandRule: superfluousDisableCommandRule,
                    compilerArguments: compilerArguments
                )
            }
        }
    }

    // swiftlint:disable:next function_parameter_count
    private func performLint(file: SwiftLintFile,
                             ruleID: String,
                             regions: [Region],
                             origins: [DisableOriginKey: DisableOrigin],
                             benchmark: Bool,
                             storage: RuleStorage,
                             superfluousDisableCommandRule: SuperfluousDisableCommandRule?,
                             compilerArguments: [String]) -> LintResult {
        let violations: [StyleViolation]
        let ruleTime: (String, Double)?
        if benchmark {
            let start = Date()
            violations = validate(file: file, using: storage, compilerArguments: compilerArguments)
            ruleTime = (ruleID, -start.timeIntervalSinceNow)
        } else {
            violations = validate(file: file, using: storage, compilerArguments: compilerArguments)
            ruleTime = nil
        }

        let (disabledViolationsAndRegions, enabledViolationsAndRegions) = violations.map { violation in
            (violation, regions.first { $0.contains(violation.location) })
        }.partitioned { violation, region in
            if let region {
                return isEnabled(in: region, for: violation.ruleIdentifier)
            }
            return true
        }

        let customRulesIDs: [String] = {
            guard let customRules = self as? CustomRules else {
                return []
            }
            return customRules.customRuleIdentifiers
        }()
        let ruleIDs = Self.description.allIdentifiers +
            customRulesIDs +
            (superfluousDisableCommandRule.map({ type(of: $0) })?.description.allIdentifiers ?? []) +
            [RuleIdentifier.all.stringRepresentation]
        let ruleIdentifiers = Set(ruleIDs.map { RuleIdentifier($0) })

        let accountingRegions = superfluousDisableCommandRule == nil || regions.isEmpty ? [] : file.regions(
            restrictingRuleIdentifiers: ruleIdentifiers, includingMaskedDisables: true
        )
        let superfluousDisableCommandViolations = superfluousDisableCommandViolations(
            regions: DisableRegions(accounting: accountingRegions, effective: regions),
            file: file,
            origins: origins,
            superfluousDisableCommandRule: superfluousDisableCommandRule,
            allViolations: violations
        )

        let enabledViolations: [StyleViolation]
        if file.contents.hasPrefix("#!"), !(self is any ShebangLineReportingRule) {
            enabledViolations = enabledViolationsAndRegions.compactMap { violation, _ in
                if violation.location.line == 1 {
                    return nil
                }
                return violation
            }
        } else {
            enabledViolations = enabledViolationsAndRegions.map(\.0)
        }
        let deprecatedToValidIDPairs = disabledViolationsAndRegions.flatMap { _, region -> [(String, String)] in
            let identifiers = region?.deprecatedAliasesDisabling(rule: self) ?? []
            return identifiers.map { ($0, ruleID) }
        }

        return LintResult(violations: enabledViolations + superfluousDisableCommandViolations,
                          ruleTime: ruleTime,
                          deprecatedToValidIDPairs: deprecatedToValidIDPairs)
    }
}

private extension [Region] {
    // Normally regions correspond to changes in the set of enabled rules. To detect superfluous disable command
    // rule violations effectively, we need individual regions for each disabled rule identifier.
    var perIdentifierRegions: [Region] {
        guard isNotEmpty else {
            return []
        }

        var convertedRegions = [Region]()
        var startMap: [RuleIdentifier: Location] = [:]
        var lastRegionEnd: Location?

        for region in self {
            let ruleIdentifiers = startMap.keys.sorted()
            for ruleIdentifier in ruleIdentifiers where !region.disabledRuleIdentifiers.contains(ruleIdentifier) {
                if let lastRegionEnd, let start = startMap[ruleIdentifier] {
                    let newRegion = Region(start: start, end: lastRegionEnd, disabledRuleIdentifiers: [ruleIdentifier])
                    convertedRegions.append(newRegion)
                    startMap[ruleIdentifier] = nil
                }
            }
            for ruleIdentifier in region.disabledRuleIdentifiers where startMap[ruleIdentifier] == nil {
                startMap[ruleIdentifier] = region.start
            }
            if region.disabledRuleIdentifiers.isEmpty {
                convertedRegions.append(region)
            }
            lastRegionEnd = region.end
        }

        let end = Location(file: first?.start.file, line: .max, character: .max)
        for ruleIdentifier in startMap.keys.sorted() {
            if let start = startMap[ruleIdentifier] {
                let newRegion = Region(start: start, end: end, disabledRuleIdentifiers: [ruleIdentifier])
                convertedRegions.append(newRegion)
                startMap[ruleIdentifier] = nil
            }
        }

        return convertedRegions.sorted {
            if $0.start == $1.start,
               let lhsDisabledRuleIdentifier = $0.disabledRuleIdentifiers.first,
               let rhsDisabledRuleIdentifier = $1.disabledRuleIdentifiers.first {
                return lhsDisabledRuleIdentifier < rhsDisabledRuleIdentifier
            }
            return $0.start < $1.start
        }
    }
}

/// Represents a file that can be linted for style violations and corrections after being collected.
public struct Linter {
    /// The file to lint with this linter.
    public let file: SwiftLintFile
    /// Whether or not this linter will be used to collect information from several files.
    public var isCollecting: Bool
    fileprivate let rules: [any Rule]
    fileprivate let cache: LinterCache?
    fileprivate let configuration: Configuration
    fileprivate let compilerArguments: [String]

    /// Creates a `Linter` by specifying its properties directly.
    ///
    /// - parameter file:              The file to lint with this linter.
    /// - parameter configuration:     The SwiftLint configuration to apply to this linter.
    /// - parameter cache:             The persisted cache to use for this linter.
    /// - parameter compilerArguments: The compiler arguments to use for this linter if it is to execute analyzer rules.
    public init(file: SwiftLintFile,
                configuration: Configuration = Configuration.default,
                cache: LinterCache? = nil,
                compilerArguments: [String] = []) {
        self.init(file: file, configuration: configuration, cache: cache, compilerArguments: compilerArguments,
                  includeSyntaxRules: false)
    }

    package init(
        file: SwiftLintFile,
        configuration: Configuration,
        cache: LinterCache? = nil,
        compilerArguments: [String],
        includeSyntaxRules: Bool
    ) {
        self.file = file
        self.cache = cache
        self.configuration = configuration
        self.compilerArguments = compilerArguments

        let rules = configuration.rules.filter { rule in
            if compilerArguments.isEmpty {
                return !(rule is any AnalyzerRule)
            }
            return includeSyntaxRules || rule is any AnalyzerRule || rule is SuperfluousDisableCommandRule
        }
        self.rules = rules
        self.isCollecting = rules.contains(where: { $0 is any AnyCollectingRule })
    }

    /// Returns a linter capable of checking for violations after running each rule's collection step.
    ///
    /// - parameter storage: The storage object where collected info should be saved.
    ///
    /// - returns: A linter capable of checking for violations after running each rule's collection step.
    public func collect(into storage: RuleStorage) -> CollectedLinter {
        DispatchQueue.concurrentPerform(iterations: rules.count) { idx in
            let rule = rules[idx]
            let ruleID = type(of: rule).identifier
            CurrentRule.$identifier.withValue(ruleID) {
                rule.collectInfo(for: file, into: storage, compilerArguments: compilerArguments)
            }
        }
        return CollectedLinter(from: self)
    }
}

/// Represents a file that can compute style violations and corrections for a list of rules.
///
/// A `CollectedLinter` is only created after a `Linter` has run its collection steps in `Linter.collect(into:)`.
public struct CollectedLinter {
    /// The file to lint with this linter.
    public let file: SwiftLintFile
    private let rules: [any Rule]
    private let cache: LinterCache?
    private let configuration: Configuration
    private let compilerArguments: [String]

    fileprivate init(from linter: Linter) {
        file = linter.file
        rules = linter.rules
        cache = linter.cache
        configuration = linter.configuration
        compilerArguments = linter.compilerArguments
    }

    /// Computes or retrieves style violations.
    ///
    /// - parameter storage: The storage object containing all collected info.
    ///
    /// - returns: All style violations found by this linter.
    public func styleViolations(using storage: RuleStorage) -> [StyleViolation] {
        getStyleViolations(using: storage).0
    }

    /// Returns original findings before SQLKit coalescing, including both baseline alternatives.
    /// Use these findings when writing a baseline that must preserve both rule identifiers.
    public func uncoalescedStyleViolations(using storage: RuleStorage) -> [StyleViolation] {
        getStyleViolations(using: storage).0
    }

    /// Applies a baseline to original findings before coalescing equivalent SQLKit findings.
    public func styleViolations(using storage: RuleStorage, baseline: Baseline) -> [StyleViolation] {
        deduplicateSQLKitViolations(baseline.filter(uncoalescedStyleViolations(using: storage)))
    }

    /// Preserves SQLKit alternatives when a later baseline filter needs both findings.
    package func styleViolations(using storage: RuleStorage, preservingSQLKitAlternatives: Bool) -> [StyleViolation] {
        let violations = getStyleViolations(using: storage).0
        return preservingSQLKitAlternatives ? violations : deduplicateSQLKitViolations(violations)
    }

    /// Computes or retrieves style violations and the time spent executing each rule.
    ///
    /// - parameter storage: The storage object containing all collected info.
    ///
    /// - returns: All style violations found by this linter, and the time spent executing each rule.
    public func styleViolationsAndRuleTimes(using storage: RuleStorage)
        -> ([StyleViolation], [(id: String, time: Double)]) {
        getStyleViolations(using: storage, benchmark: true)
    }

    /// Preserves SQLKit alternatives when a later baseline filter needs both findings.
    package func styleViolationsAndRuleTimes(using storage: RuleStorage, preservingSQLKitAlternatives: Bool)
        -> ([StyleViolation], [(id: String, time: Double)]) {
        let (violations, times) = getStyleViolations(using: storage, benchmark: true)
        return (preservingSQLKitAlternatives ? violations : deduplicateSQLKitViolations(violations), times)
    }

    private func getStyleViolations(using storage: RuleStorage,
                                    benchmark: Bool = false) -> ([StyleViolation], [(id: String, time: Double)]) {
        guard !rules.isEmpty else {
            // Nothing to validate if there are no active rules!
            return ([], [])
        }

        let snapshot = rules.contains { $0 is any ByteOrderMarkRule } ? file.utf8Snapshot() : nil
        let byteOrderMark: LinterCache.ByteOrderMark? = snapshot?.hasLeadingByteOrderMark == true ? .utf8 : nil
        if let cached = cachedStyleViolations(benchmark: benchmark, byteOrderMark: byteOrderMark) {
            return cached
        }

        let regions = file.regions()
        let superfluousDisableCommandRule = rules.first(where: {
            $0 is SuperfluousDisableCommandRule
        }) as? SuperfluousDisableCommandRule
        let origins: [DisableOriginKey: DisableOrigin]
        if let superfluousDisableCommandRule,
           regions.contains(where: { $0.isRuleDisabled(superfluousDisableCommandRule) }) {
            origins = disableOrigins(in: file)
        } else {
            origins = [:]
        }
        let validationResults: [LintResult] = rules.parallelMap { rule in
            let checksByteOrderMark = rule is any ByteOrderMarkRule
            guard let input = checksByteOrderMark ? snapshot : file else {
                return LintResult(violations: [], ruleTime: nil, deprecatedToValidIDPairs: [])
            }
            let inputRegions = checksByteOrderMark ? input.regions() : regions
            let inputOrigins: [DisableOriginKey: DisableOrigin]
            if checksByteOrderMark, let superfluousDisableCommandRule,
               inputRegions.contains(where: { $0.isRuleDisabled(superfluousDisableCommandRule) }) {
                inputOrigins = disableOrigins(in: input)
            } else {
                inputOrigins = checksByteOrderMark ? [:] : origins
            }
            return rule.lint(file: input, regions: inputRegions, origins: inputOrigins,
                             benchmark: benchmark, storage: storage,
                             superfluousDisableCommandRule: superfluousDisableCommandRule,
                             globalConfiguration: configuration.globalConfiguration,
                             compilerArguments: compilerArguments)
        }
        let undefinedSuperfluousCommandViolations = undefinedSuperfluousCommandViolations(
            file: file, regions: regions, configuration: configuration,
            superfluousDisableCommandRule: superfluousDisableCommandRule)

        let violations = validationResults.flatMap(\.violations) + undefinedSuperfluousCommandViolations
        let ruleTimes = validationResults.compactMap(\.ruleTime)
        var deprecatedToValidIdentifier = [String: String]()
        for (key, value) in validationResults.flatMap(\.deprecatedToValidIDPairs) {
            deprecatedToValidIdentifier[key] = value
        }

        if let cache, let path = file.path {
            cache.cache(violations: violations, forFile: path, configuration: configuration,
                        byteOrderMark: byteOrderMark)
        }

        for (deprecatedIdentifier, identifier) in deprecatedToValidIdentifier {
            Issue.renamedIdentifier(old: deprecatedIdentifier, new: identifier).print()
        }

        // Free some memory used for this file's caches. They shouldn't be needed after this point.
        file.invalidateCache()

        return (violations, ruleTimes)
    }

    /// Coalesces equivalent SQLKit findings after directive and baseline filtering.
    package func deduplicateSQLKitViolations(_ violations: [StyleViolation]) -> [StyleViolation] {
        guard let assembly = rules.first(where: { type(of: $0).identifier == SQLKitFindingPolicy.assemblyIdentifier }),
              let raw = rules.first(where: { type(of: $0).identifier == SQLKitFindingPolicy.rawIdentifier }),
              assembly.createConfigurationDescription(exclusiveOptions: SQLKitFindingPolicy.optionKeys)
                  == raw.createConfigurationDescription(exclusiveOptions: SQLKitFindingPolicy.optionKeys) else {
            return violations
        }
        return violations.filter { violation in
            if violation.ruleIdentifier == SQLKitFindingPolicy.rawIdentifier {
                guard let other = violations.first(where: {
                    $0.ruleIdentifier == SQLKitFindingPolicy.assemblyIdentifier && $0.location == violation.location
                }) else { return true }
                return violation.severity > other.severity
            }
            if violation.ruleIdentifier == SQLKitFindingPolicy.assemblyIdentifier {
                return !violations.contains { other in
                    other.ruleIdentifier == SQLKitFindingPolicy.rawIdentifier && other.location == violation.location &&
                        other.severity > violation.severity
                }
            }
            return true
        }
    }

    private func cachedStyleViolations(benchmark: Bool = false, byteOrderMark: LinterCache.ByteOrderMark? = nil)
        -> ([StyleViolation], [(id: String, time: Double)])? {
        let start = Date()
        guard let cache, let file = file.path,
              let cachedViolations = cache.violations(forFile: file, configuration: configuration,
                                                      byteOrderMark: byteOrderMark) else {
            return nil
        }

        var ruleTimes = [(id: String, time: Double)]()
        if benchmark {
            // let's assume that all rules should have the same duration and split the duration among them
            let totalTime = -start.timeIntervalSinceNow
            let fractionedTime = totalTime / TimeInterval(rules.count)
            ruleTimes = rules.compactMap { rule in
                let id = type(of: rule).identifier
                return (id, fractionedTime)
            }
        }

        return (cachedViolations, ruleTimes)
    }

    /// Applies corrections for all rules to this file, returning performed corrections.
    ///
    /// - parameter storage: The storage object containing all collected info.
    ///
    /// - returns: All corrections that were applied.
    public func correct(using storage: RuleStorage) -> [String: Int] {
        if let violations = cachedStyleViolations()?.0, violations.isEmpty {
            return [:]
        }

        if file.parserDiagnostics.isNotEmpty {
            queuedPrintError(
                """
                warning: Skipping correcting file '\(file.path?.filepath ?? "<nopath>")' \
                because it produced Swift parser errors
                """
            )
            queuedPrintError(toJSON(["diagnostics": file.parserDiagnostics]))
            return [:]
        }

        var corrections = [String: Int]()
        let globalConfiguration = configuration.globalConfiguration
        for rule in rules.compactMap({ $0 as? any CorrectableRule }) {
            // Set rule context before checking shouldRun to allow file property access
            let ruleCorrections = CurrentRule.$identifier.withValue(type(of: rule).identifier) { () -> Int? in
                guard rule.shouldRun(onFile: file) else {
                    return nil
                }
                return CurrentRule.$configuration.withValue(globalConfiguration) {
                    rule.correct(file: file, using: storage, compilerArguments: compilerArguments)
                }
            }
            if let corrected = ruleCorrections, corrected != 0 {
                corrections[type(of: rule).description.identifier] = corrected
                if !file.isVirtual {
                    file.invalidateCache()
                }
            }
        }
        return corrections
    }

    /// Formats the file associated with this linter.
    ///
    /// - parameter useTabs:     Should the file be formatted using tabs?
    /// - parameter indentWidth: How many spaces should be used per indentation level.
    public func format(useTabs: Bool, indentWidth: Int) {
        let formattedContents = try? file.file.format(trimmingTrailingWhitespace: true,
                                                      useTabs: useTabs,
                                                      indentWidth: indentWidth)
        if let formattedContents {
            file.write(formattedContents)
        }
    }

    private func undefinedSuperfluousCommandViolations(file: SwiftLintFile,
                                                       regions: [Region],
                                                       configuration: Configuration,
                                                       superfluousDisableCommandRule: SuperfluousDisableCommandRule?
        ) -> [StyleViolation] {
        guard regions.isNotEmpty, let superfluousDisableCommandRule else {
            return []
        }

        let allCustomIdentifiers =
            (configuration.rules.first { $0 is CustomRules } as? CustomRules)?
            .configuration.customRuleConfigurations.map { RuleIdentifier($0.identifier) } ?? []
        let allRuleIdentifiers = RuleRegistry.shared.list.allValidIdentifiers().map { RuleIdentifier($0) }
        let allValidIdentifiers = Set(allCustomIdentifiers + allRuleIdentifiers + [.all])
        let superfluousRuleIdentifier = RuleIdentifier(SuperfluousDisableCommandRule.identifier)

        // A written command can span several regions; diagnose its unknown identifiers only once.
        let commands = file.commands
        return commands.enumerated().flatMap { index, command -> [StyleViolation] in
            guard command.action == .disable else { return [] }
            if previousCommandIsSuppressed(command, regions: regions, identifier: superfluousRuleIdentifier) {
                return []
            }
            let line: Int
            switch command.modifier {
            case .previous: line = command.line - 1
            case .next: line = command.line + 1
            case nil, .this: line = command.line
            case .invalid: return []
            }
            let start = Location(
                file: file.path, line: line, character: command.modifier == nil ? command.range?.upperBound : nil
            )
            return command.ruleIdentifiers.sorted().compactMap { id in
                guard !allValidIdentifiers.contains(id) else { return nil }
                let end = unknownDisableEnd(command, id: id, line: line, following: commands.dropFirst(index + 1))
                guard let region = regions.first(where: {
                    $0.start <= end && $0.end >= start && $0.disabledRuleIdentifiers.contains(id) &&
                        !$0.disabledRuleIdentifiers.contains(.all) &&
                        !$0.disabledRuleIdentifiers.contains(superfluousRuleIdentifier)
                }) else { return nil }
                let location = max(start, region.start)
                let diagnosticLocation: Location
                if location.character == .max, let line = location.line, line < .max {
                    // The synthetic end-of-line event represents the beginning of the next line.
                    diagnosticLocation = Location(file: file.path, line: line + 1)
                } else {
                    diagnosticLocation = location
                }
                return StyleViolation(
                    ruleDescription: type(of: superfluousDisableCommandRule).description,
                    severity: superfluousDisableCommandRule.configuration.severity,
                    location: diagnosticLocation,
                    reason: superfluousDisableCommandRule.reason(forNonExistentRule: id.stringRepresentation)
                )
            }
        }
    }

    private func previousCommandIsSuppressed(
        _ command: Command, regions: [Region], identifier: RuleIdentifier
    ) -> Bool {
        guard command.modifier == .previous else { return false }
        let source = Location(file: file.path, line: command.line, character: command.range?.upperBound)
        return regions.contains {
            $0.contains(source) && ($0.disabledRuleIdentifiers.contains(.all) ||
                $0.disabledRuleIdentifiers.contains(identifier))
        }
    }

    private func unknownDisableEnd(
        _ command: Command, id: RuleIdentifier, line: Int, following: ArraySlice<Command>
    ) -> Location {
        if command.modifier != nil {
            return Location(file: file.path, line: line, character: .max - 1)
        }
        guard let enable = following.first(where: {
            $0.modifier == nil && $0.action == .enable && $0.ruleIdentifiers.contains(id)
        }) else {
            return Location(file: file.path, line: .max, character: .max)
        }
        guard let upperBound = enable.range?.upperBound, upperBound > 0 else {
            return Location(file: file.path, line: max(enable.line - 1, 0), character: .max)
        }
        return Location(file: file.path, line: enable.line, character: upperBound - 1)
    }
}

private extension SwiftLintFile {
    var isEmpty: Bool {
        contents.isEmpty || contents == "\n"
    }
}
