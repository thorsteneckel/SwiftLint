import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct BlanketDisableCommandRule: Rule, SourceKitFreeRule {
    var configuration = BlanketDisableCommandConfiguration()

    static let description = RuleDescription(
        identifier: "blanket_disable_command",
        name: "Blanket Disable Command",
        description: """
                     `swiftlint:disable` commands should use `next`, `this` or `previous` to disable rules for a \
                     single line, or `swiftlint:enable` to re-enable the rules immediately after the violations \
                     to be ignored, instead of disabling the rule for the rest of the file.
                     """,
        rationale: """
        The intent of this rule is to prevent code like

        ```
        // swiftlint:disable force_unwrapping
        let foo = bar!
        ```

        which disables the `force_unwrapping` rule for the remainder of the file, instead of just for the specific \
        violation.

        `next`, `this`, or `previous` can be used to restrict the disable command's scope to a single line, or it \
        can be re-enabled after the violations.

        To disable this rule in code you will need to do something like

        ```
        // swiftlint:disable:next blanket_disable_command
        // swiftlint:disable force_unwrapping
        ```
        """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            // swiftlint:disable unused_import
            // swiftlint:enable unused_import
            """,
            """
            // swiftlint:disable unused_import unused_declaration
            // swiftlint:enable unused_import
            // swiftlint:enable unused_declaration
            """,
            "// swiftlint:disable:this unused_import",
            "// swiftlint:disable:next unused_import",
            "// swiftlint:disable:previous unused_import",
        ]),
        triggeringExamples: #examples([
            "// swiftlint:disable ↓unused_import",
            """
            // swiftlint:disable unused_import ↓unused_declaration
            // swiftlint:enable unused_import
            """,
            """
            // swiftlint:disable unused_import
            // swiftlint:disable ↓unused_import
            // swiftlint:enable unused_import
            """,
            """
            // swiftlint:enable ↓unused_import
            """,
            "// swiftlint:disable all",
        ]).skipWrappingInCommentTests().skipDisableCommandTests()
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        var violations: [StyleViolation] = []
        var ruleIdentifierToCommandMap: [RuleIdentifier: Command] = [:]
        var disabledRuleIdentifiers: Set<RuleIdentifier> = []
        let context = CommandLocationContext(file: file)

        for command in file.commands {
            if command.action == .disable {
                violations += validateAlreadyDisabledRules(
                    for: command,
                    in: context,
                    disabledRuleIdentifiers: disabledRuleIdentifiers
                )
            }

            if command.action == .enable {
                violations += validateAlreadyEnabledRules(
                    for: command,
                    in: context,
                    disabledRuleIdentifiers: disabledRuleIdentifiers
                )
            }

            if command.modifier != nil {
                continue
            }

            if command.action == .disable {
                disabledRuleIdentifiers.formUnion(command.ruleIdentifiers)
                command.ruleIdentifiers.forEach { ruleIdentifierToCommandMap[$0] = command }
            }
            if command.action == .enable {
                disabledRuleIdentifiers.subtract(command.ruleIdentifiers)
                command.ruleIdentifiers.forEach { ruleIdentifierToCommandMap.removeValue(forKey: $0) }
            }
        }

        violations += validateBlanketDisables(
            in: context,
            disabledRuleIdentifiers: disabledRuleIdentifiers,
            ruleIdentifierToCommandMap: ruleIdentifierToCommandMap
        )
        violations += validateAlwaysBlanketDisable(in: context)

        return violations
    }

    private func violation(
        for command: Command,
        ruleIdentifier: RuleIdentifier,
        in context: CommandLocationContext,
        reason: String
    ) -> StyleViolation {
        violation(for: command, ruleIdentifier: ruleIdentifier.stringRepresentation, in: context, reason: reason)
    }

    private func violation(
        for command: Command,
        ruleIdentifier: String,
        in context: CommandLocationContext,
        reason: String
    ) -> StyleViolation {
        StyleViolation(
            ruleDescription: Self.description,
            severity: configuration.severity,
            location: command.location(of: ruleIdentifier, in: context),
            reason: reason
        )
    }

    private func validateAlreadyDisabledRules(
        for command: Command,
        in context: CommandLocationContext,
        disabledRuleIdentifiers: Set<RuleIdentifier>
    ) -> [StyleViolation] {
        let alreadyDisabledRuleIdentifiers = command.ruleIdentifiers.intersection(disabledRuleIdentifiers)
        return alreadyDisabledRuleIdentifiers.map {
            let reason = "The disabled '\($0.stringRepresentation)' rule was already disabled"
            return violation(for: command, ruleIdentifier: $0, in: context, reason: reason)
        }
    }

    private func validateAlreadyEnabledRules(
        for command: Command,
        in context: CommandLocationContext,
        disabledRuleIdentifiers: Set<RuleIdentifier>
    ) -> [StyleViolation] {
        let notDisabledRuleIdentifiers = command.ruleIdentifiers.subtracting(disabledRuleIdentifiers)
        return notDisabledRuleIdentifiers.map {
            let reason = "The enabled '\($0.stringRepresentation)' rule was not disabled"
            return violation(for: command, ruleIdentifier: $0, in: context, reason: reason)
        }
    }

    private func validateBlanketDisables(
        in context: CommandLocationContext,
        disabledRuleIdentifiers: Set<RuleIdentifier>,
        ruleIdentifierToCommandMap: [RuleIdentifier: Command]
    ) -> [StyleViolation] {
        let allowedRuleIdentifiers = configuration.allowedRuleIdentifiers.union(
            configuration.alwaysBlanketDisableRuleIdentifiers
        )
        return disabledRuleIdentifiers.compactMap { disabledRuleIdentifier in
            if allowedRuleIdentifiers.contains(disabledRuleIdentifier.stringRepresentation) {
                return nil
            }

            if let command = ruleIdentifierToCommandMap[disabledRuleIdentifier] {
                let reason = """
                             Use 'next', 'this' or 'previous' instead to disable the \
                             '\(disabledRuleIdentifier.stringRepresentation)' rule once, \
                             or re-enable it as soon as possible`
                             """
                return violation(for: command, ruleIdentifier: disabledRuleIdentifier, in: context, reason: reason)
            }
            return nil
        }
    }

    private func validateAlwaysBlanketDisable(in context: CommandLocationContext) -> [StyleViolation] {
        var violations: [StyleViolation] = []

        guard configuration.alwaysBlanketDisableRuleIdentifiers.isEmpty == false else {
            return []
        }

        for command in context.file.commands {
            let ruleIdentifiers: Set<String> = Set(command.ruleIdentifiers.map(\.stringRepresentation))
            let intersection = ruleIdentifiers.intersection(configuration.alwaysBlanketDisableRuleIdentifiers)
            if command.action == .enable {
                violations.append(contentsOf: intersection.map {
                    let reason = "The '\($0)' rule applies to the whole file and thus doesn't need to be re-enabled"
                    return violation(for: command, ruleIdentifier: $0, in: context, reason: reason)
                })
            } else if command.modifier != nil {
                violations.append(contentsOf: intersection.map {
                    let reason = "The '\($0)' rule applies to the whole file and thus cannot be disabled locally " +
                                 "with 'previous', 'this' or 'next'"
                    return violation(for: command, ruleIdentifier: $0, in: context, reason: reason)
                })
            }
        }

        return violations
    }
}

private final class CommandLocationContext {
    let file: SwiftLintFile
    lazy var sourceLines = file.locationConverter.sourceLines

    init(file: SwiftLintFile) {
        self.file = file
    }
}

private extension Command {
    func location(of ruleIdentifier: String, in context: CommandLocationContext) -> Location {
        let file = context.file
        let sourceLines = context.sourceLines
        guard line > 0, line <= sourceLines.count, let range, range.lowerBound > 0 else {
            return Location(file: file.path, line: line, character: range?.upperBound)
        }
        let utf16 = sourceLines[line - 1].utf16
        guard let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound - 1, limitedBy: utf16.endIndex),
              let upper = utf16.index(utf16.startIndex, offsetBy: range.upperBound - 1, limitedBy: utf16.endIndex)
        else {
            return Location(file: file.path, line: line, character: range.upperBound)
        }
        let command = String(decoding: utf16[lower..<upper], as: UTF16.self)
        let arguments = command.components(separatedBy: " - ").first ?? command
        let column = identifierColumn(ruleIdentifier, in: arguments, startingAt: range.lowerBound)
        return Location(file: file.path, line: line, character: column ?? range.upperBound)
    }

    private func identifierColumn(_ identifier: String, in command: String, startingAt start: Int) -> Int? {
        var token = ""
        var offset = 0
        var tokenOffset = 0
        var hasAction = false
        for scalar in command.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !token.isEmpty {
                    if hasAction, token == identifier {
                        return start + tokenOffset
                    }
                    hasAction = true
                    token = ""
                }
                offset += scalar.value > 0xFFFF ? 2 : 1
                tokenOffset = offset
            } else {
                token.unicodeScalars.append(scalar)
                offset += scalar.value > 0xFFFF ? 2 : 1
            }
        }
        return hasAction && token == identifier ? start + tokenOffset : nil
    }
}
