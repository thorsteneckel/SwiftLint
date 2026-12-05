import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EnvironmentKeySpellingRule: Rule {
    var configuration = EnvironmentKeySpellingConfiguration()

    private static let serviceKeys = ["expected_keys": ["SERVICE_URL", "http_proxy"]]

    static let description = RuleDescription(
        identifier: "environment_key_spelling",
        name: "Environment Key Spelling",
        description: "Use the configured spelling when reading an environment variable.",
        rationale: """
            On platforms with case-sensitive environment keys, a spelling mistake can silently return no value.
            Set `expected_keys` to the exact names your project or deployment defines. The rule compares literal
            ASCII keys case-insensitively and reports spellings outside that list. Unlisted keys, dynamic keys,
            and other dictionaries are left alone. Both uppercase and lowercase names can be configured.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            #"getenv("Service_Url")"#.asExample(),
            #"Darwin.getenv("SERVICE_URL")"#.asExample(configuration: serviceKeys),
            #"Glibc.getenv("http_proxy")"#.asExample(configuration: serviceKeys),
            #"Foundation.ProcessInfo.processInfo.environment["unrelated_key"]"#.asExample(configuration: serviceKeys),
            #"config.environment["service_url"]"#.asExample(configuration: serviceKeys),
        ],
        triggeringExamples: [
            #"Foundation.ProcessInfo.processInfo.environment[↓"Service_Url"]"#.asExample(configuration: serviceKeys),
            #"Darwin.getenv(↓"HTTP_PROXY")"#.asExample(configuration: serviceKeys),
            """
            import Foundation
            let endpoint = ProcessInfo.processInfo.environment[↓"service_url"]
            """.asExample(configuration: serviceKeys),
        ]
    )
}

private extension EnvironmentKeySpellingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var importsProcessInfo = false
        private var importsGetenv = false
        private var fileNames = Set<String>()
        private let cLibraries: Set<String> = ["Darwin", "Glibc", "Musl", "Android", "ucrt"]
        private lazy var spellings = Dictionary(grouping: configuration.expectedKeys.filter(\.isASCIIKey)) {
            $0.lowercased()
        }

        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            guard configuration.expectedKeys.isNotEmpty else { return .skipChildren }
            for item in node.statements {
                if let declaration = item.item.as(ImportDeclSyntax.self) {
                    recordImport(declaration)
                } else if let declaration = item.item.as(DeclSyntax.self) {
                    fileNames.formUnion(declaration.environmentLookupNames)
                }
            }
            return .visitChildren
        }

        private func recordImport(_ declaration: ImportDeclSyntax) {
            guard let module = declaration.path.first?.name.text else { return }
            let symbol = declaration.importKindSpecifier == nil ? nil : declaration.path.last?.name.text
            if module == "Foundation", symbol == nil || symbol == "ProcessInfo" {
                importsProcessInfo = true
            }
            if cLibraries.contains(module) || module == "Foundation", symbol == nil || symbol == "getenv" {
                importsGetenv = true
            }
            if let symbol, !cLibraries.contains(module), module != "Foundation" {
                fileNames.insert(symbol)
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.trailingClosure == nil, let argument = node.arguments.onlyElement, argument.label == nil,
                  let names = node.calledExpression.environmentPath, names.last?.text == "getenv",
                  let root = names.first, isUnshadowed(root) else { return }
            if names.count == 2, cLibraries.contains(root.text) {
                check(argument.expression)
            } else if names.count == 1, importsGetenv {
                check(argument.expression)
            }
        }

        override func visitPost(_ node: SubscriptCallExprSyntax) {
            guard let argument = node.arguments.onlyElement, argument.label == nil,
                  let names = node.calledExpression.environmentPath, let root = names.first else { return }
            switch names.map(\.text) {
            case ["Foundation", "ProcessInfo", "processInfo", "environment"]: break
            case ["ProcessInfo", "processInfo", "environment"] where importsProcessInfo: break
            default: return
            }
            if isUnshadowed(root) {
                check(argument.expression)
            }
        }

        private func isUnshadowed(_ root: TokenSyntax) -> Bool {
            guard let identifier = Identifier(root), !fileNames.contains(root.text) else { return false }
            for result in root.lookup(identifier) {
                if result.names.isNotEmpty {
                    return false
                }
                if case let .lookForMembers(scope) = result, let group = scope.asProtocol((any DeclGroupSyntax).self),
                   group.memberBlock.members.contains(where: { $0.decl.environmentLookupNames.contains(root.text) }) {
                    return false
                }
            }
            return true
        }

        private func check(_ expression: ExprSyntax) {
            guard let value = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, value.isASCIIKey,
                  !configuration.expectedKeys.contains(value), let expected = spellings[value.lowercased()] else {
                return
            }
            let alternatives = expected.sorted().map { "`\($0)`" }.joined(separator: " or ")
            violations.append(ReasonedRuleViolation(
                position: expression.positionAfterSkippingLeadingTrivia,
                reason: "Use \(alternatives) when reading this environment variable"
            ))
        }
    }
}

private extension ExprSyntax {
    var environmentPath: [TokenSyntax]? {
        if let reference = `as`(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
            return [reference.baseName]
        }
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              var path = member.base?.environmentPath else { return nil }
        path.append(member.declName.baseName)
        return path
    }
}

private extension DeclSyntax {
    var environmentLookupNames: [String] {
        if let name = asProtocol((any NamedDeclSyntax).self)?.name.text {
            return [name]
        }
        if let conditional = `as`(IfConfigDeclSyntax.self) {
            return conditional.clauses.flatMap { clause in
                clause.elements?.as(CodeBlockItemListSyntax.self)?.flatMap {
                    $0.item.as(DeclSyntax.self)?.environmentLookupNames ?? []
                } ?? []
            }
        }
        return `as`(VariableDeclSyntax.self)?.bindings.flatMap { binding in
            binding.pattern.tokens(viewMode: .sourceAccurate).compactMap { token in
                if case let .identifier(name) = token.tokenKind {
                    name
                } else {
                    nil
                }
            }
        } ?? []
    }
}

private extension String {
    var isASCIIKey: Bool {
        !isEmpty && utf8.allSatisfy { $0 < 128 }
    }
}
