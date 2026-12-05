import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NumberedIdentifierStyleRule: Rule {
    var configuration = NumberedIdentifierStyleConfiguration()

    static let description = RuleDescription(
        identifier: "numbered_identifier_style",
        name: "Numbered Identifier Style",
        description: "Use a configured style for trailing numbers in identifiers",
        rationale: """
            A project may choose how trailing numbers appear in names. This optional rule checks ASCII identifier
            patterns, local function, initializer, subscript, macro and closure parameter names, enum case names,
            and function names. It includes local, global, and member bindings, but skips overridden declarations
            and their parameters. External argument labels, type names, call sites, synthesized declarations,
            and non-ASCII identifiers are not checked.

            `normalcase` (the default) disallows an underscore directly before a trailing number; `snake_case`
            requires one; `non_integer` disallows trailing numbers. Names consisting of an underscore followed
            by digits are allowed in all three styles. Other digits are not checked. These choices concern trailing
            numbers, not the letter casing of the rest of the name. Set `check_methods` to false to skip function names.
            Add domain names or API names such as `SHA256` and `ipv6` to `allowed_identifiers` as needed.
            Existing `identifier_name` settings may already prohibit underscores and should be coordinated.
            The rule does not rename identifiers or prove that a rename would be safe.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let frame2 = 1",
            "let frame_2 = 1".asExample(configuration: ["enforced_style": "snake_case"]),
            "let frame = 1".asExample(configuration: ["enforced_style": "non_integer"]),
            "let ipv6 = 1".asExample(configuration: ["enforced_style": "non_integer", "allowed_identifiers": ["ipv6"]]),
            "func run_2() {}".asExample(configuration: ["check_methods": false]),
            "func compute2(_ input2: Int) {}",
            "class Child: Parent { override func run_2() {} }",
            "class Child: Parent { override init(_ input_2: Int) {} }",
            "class Child: Parent { override subscript(index_2: Int) -> Int { 0 } }",
            "let frame_2width = 1; let _1 = 1",
            "let résumé_2 = 1",
            "let text = \"frame_2\" // frame_3",
        ]),
        triggeringExamples: #examples([
            "let ↓frame_2 = 1",
            "let ↓frame2 = 1".asExample(configuration: ["enforced_style": "snake_case"]),
            "let ↓frame2 = 1".asExample(configuration: ["enforced_style": "non_integer"]),
            "func ↓compute_2() {}",
            "func compute(_ ↓input_2: Int) {}",
            "enum Phase { case ↓stage_2 }",
            "func f() { for ↓frame_1 in frames {} }",
            "let ↓frame_1 = 1, ↓frame_2 = 2",
        ])
    )
}

private extension NumberedIdentifierStyleRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IdentifierPatternSyntax) {
            var ancestor = node.parent
            while let current = ancestor {
                if let declaration = current.as(VariableDeclSyntax.self) {
                    guard !declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.override) })
                    else { return }
                    break
                }
                if current.is(CodeBlockSyntax.self) || current.is(SourceFileSyntax.self) {
                    break
                }
                ancestor = current.parent
            }
            check(node.identifier)
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard configuration.checkMethods,
                  !node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.override) }) else { return }
            check(node.name)
        }

        override func visitPost(_ node: FunctionParameterSyntax) {
            var ancestor = node.parent
            while let current = ancestor {
                if let declaration = current.as(FunctionDeclSyntax.self) {
                    guard !declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.override) })
                    else { return }
                    break
                }
                if let declaration = current.as(InitializerDeclSyntax.self) {
                    guard !declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.override) })
                    else { return }
                    break
                }
                if let declaration = current.as(SubscriptDeclSyntax.self) {
                    guard !declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.override) })
                    else { return }
                    break
                }
                if current.is(CodeBlockSyntax.self) || current.is(SourceFileSyntax.self) {
                    break
                }
                ancestor = current.parent
            }
            check(node.secondName ?? node.firstName)
        }

        override func visitPost(_ node: ClosureParameterSyntax) {
            check(node.secondName ?? node.firstName)
        }

        override func visitPost(_ node: ClosureShorthandParameterSyntax) {
            check(node.name)
        }

        override func visitPost(_ node: EnumCaseElementSyntax) {
            check(node.name)
        }

        private func check(_ token: TokenSyntax) {
            guard token.presence == .present, case .identifier = token.tokenKind else { return }
            let raw = token.text
            let name = raw.hasPrefix("`") && raw.hasSuffix("`") ? String(raw.dropFirst().dropLast()) : raw
            guard !configuration.allowedIdentifiers.contains(name) else { return }
            let bytes = Array(name.utf8)
            guard !bytes.isEmpty, bytes.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || $0 == 95
            }) else { return }
            var start = bytes.count
            while start > 0, (48...57).contains(bytes[start - 1]) {
                start -= 1
            }
            guard start < bytes.count else { return }
            let precededByUnderscore = start > 0 && bytes[start - 1] == 95
            let isImplicitParameterName = start == 1 && precededByUnderscore
            let violates = switch configuration.enforcedStyle {
            case .normalcase: precededByUnderscore && !isImplicitParameterName
            case .snakeCase: !precededByUnderscore
            case .nonInteger: !isImplicitParameterName
            }
            if violates {
                violations.append(token.positionAfterSkippingLeadingTrivia)
            }
        }
    }
}
