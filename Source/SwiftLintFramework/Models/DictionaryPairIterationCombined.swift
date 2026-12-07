import Foundation
import SwiftLintBuiltInRules
import SwiftLintCore

/// Runs the configured lint and analyzer rules together for a file on disk.
public enum DictionaryPairIterationCombined {
    public enum Failure: Error {
        case missingCompilerArguments
        case unreadableOrChangedFile
        case conflictingSeverityOptions
    }

    /// Returns severity-adjusted original findings for a baseline and the filtered, coalesced findings.
    public static func validate(
        file: SwiftLintFile,
        configuration: Configuration,
        compilerArguments: [String],
        baseline: Baseline? = nil
    ) throws -> (unfiltered: [StyleViolation], violations: [StyleViolation]) {
        guard !compilerArguments.isEmpty else { throw Failure.missingCompilerArguments }
        guard !(configuration.strict && configuration.lenient) else { throw Failure.conflictingSeverityOptions }
        guard let path = file.path, let before = try? String(contentsOf: path, encoding: .utf8),
              before == file.contents else { throw Failure.unreadableOrChangedFile }
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration, compilerArguments: compilerArguments,
                            includeSyntaxRules: true).collect(into: storage)
        let findings = linter.styleViolations(using: storage)
        guard let after = try? String(contentsOf: path, encoding: .utf8), before == after else {
            throw Failure.unreadableOrChangedFile
        }
        let unfiltered = findings.map { finding in
            if configuration.strict {
                return finding.with(severity: .error)
            }
            if configuration.lenient {
                return finding.with(severity: .warning)
            }
            return finding
        }
        let baselineFiltered = baseline?.filter(unfiltered) ?? unfiltered
        let filtered = linter.deduplicateSQLKitViolations(baselineFiltered)
        let pairs = DictionaryPairIterationLocations.pairs(in: file)
        let result = filtered.filter { candidate in
            if candidate.ruleIdentifier == "prefer_dictionary_pair_iteration" {
                return !filtered.contains { other in
                    other.ruleIdentifier == "prefer_dictionary_pair_iteration_analyzer" &&
                        other.severity > candidate.severity && pairs.contains {
                            $0.0 == candidate.location && $0.1 == other.location
                        }
                }
            }
            if candidate.ruleIdentifier == "prefer_dictionary_pair_iteration_analyzer" {
                return !filtered.contains { other in
                    other.ruleIdentifier == "prefer_dictionary_pair_iteration" &&
                        other.severity >= candidate.severity && pairs.contains {
                            $0.0 == other.location && $0.1 == candidate.location
                        }
                }
            }
            return true
        }
        guard let final = try? String(contentsOf: path, encoding: .utf8), final == before else {
            throw Failure.unreadableOrChangedFile
        }
        return (unfiltered, result)
    }
}
