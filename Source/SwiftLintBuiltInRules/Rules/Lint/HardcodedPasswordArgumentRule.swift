import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct HardcodedPasswordArgumentRule: Rule {
    var configuration = HardcodedPasswordArgumentConfiguration()

    private static let loginCalls = ["additional_calls": ["Service.login"]]

    static let description = RuleDescription(
        identifier: "hardcoded_password_argument",
        name: "Hardcoded Password Argument",
        description: "Supply passwords to credential APIs at runtime instead of embedding them in source",
        rationale: """
            A password compiled into an application can be recovered from its source or binary. This rule checks
            nonempty literal `password:` arguments and immutable local aliases passed to Foundation's
            `URLCredential` initializer. Register project APIs by their exact call spelling in `additional_calls`,
            for example `Service.login`. Matching declarations also check for literal `password` defaults.
            Allow specific example values with `allowed_placeholders`, or list test fixture directories in
            `excluded_directories`. The diagnostic omits the literal value.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            "Foundation.URLCredential(user: user, password: password, persistence: .none)".asExample(),
            #"Foundation.URLCredential(user: user, password: "", persistence: .none)"#.asExample(),
            #"Service.login(password: "sample")"#.asExample(),
            #"Service.login(password: "<fixture>")"#.asExample(configuration: [
                "additional_calls": ["Service.login"],
                "allowed_placeholders": ["<fixture>"],
            ]),
        ],
        triggeringExamples: [
            #"Foundation.URLCredential(user: user, password: ↓"sample", persistence: .none)"#.asExample(),
            #"Service.login(password: ↓"example")"#.asExample(configuration: loginCalls),
            """
            import Foundation
            let credentials = URLCredential(user: username, password: ↓"sample", persistence: .forSession)
            """.asExample(),
        ]
    )
}

private extension HardcodedPasswordArgumentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var importsCredentials = false
        private var hiddenNames = Set<String>()

        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            if let directories = file.path?.deletingLastPathComponent().pathComponents,
               !configuration.excludedDirectories.isDisjoint(with: directories) {
                return .skipChildren
            }
            for item in node.statements {
                if let declaration = item.item.as(ImportDeclSyntax.self) {
                    let module = declaration.path.first?.name.text
                    if module == "Foundation" || module == "FoundationNetworking" {
                        let symbol = declaration.path.last?.name.text
                        if declaration.importKindSpecifier == nil || symbol == "URLCredential" {
                            importsCredentials = true
                        }
                    } else if declaration.importKindSpecifier != nil, let symbol = declaration.path.last?.name.text {
                        hiddenNames.insert(symbol)
                    }
                } else if let declaration = item.item.as(DeclSyntax.self) {
                    hiddenNames.formUnion(declaration.credentialNames)
                }
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let argument = node.arguments.first(where: { $0.label?.text == "password" }),
                  isHardcoded(argument.expression),
                  var path = node.calledExpression.credentialPath, let root = path.first else { return }
            if path.last?.text == "init" {
                path.removeLast()
            }
            let name = path.map(\.text).joined(separator: ".")
            if !configuration.additionalCalls.contains(name), !isFoundationCredential(name, root: root, call: node) {
                return
            }
            violations.append(argument.expression.positionAfterSkippingLeadingTrivia)
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard configuration.additionalCalls.isNotEmpty, let path = node.credentialPath,
                  configuration.additionalCalls.contains(path) else { return }
            for parameter in node.signature.parameterClause.parameters where parameter.firstName.text == "password" {
                if let value = parameter.defaultValue?.value, isHardcoded(value) {
                    violations.append(value.positionAfterSkippingLeadingTrivia)
                }
            }
        }

        private func isHardcoded(_ expression: ExprSyntax) -> Bool {
            var source = expression
            while let name = source.as(DeclReferenceExprSyntax.self)?.baseName {
                guard let identifier = Identifier(name), let first = name.lookup(identifier).first,
                      case let .fromScope(_, names) = first, let match = names.onlyElement,
                      case let .identifier(pattern, _) = match,
                      let binding = pattern.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                      let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty,
                      let scope = declaration.parent?.parent?.parent,
                      scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self),
                      let value = binding.initializer?.value, value.endPosition <= name.position else { return false }
                source = value
            }
            guard let value = source.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
            return value.isNotEmpty && !configuration.allowedPlaceholders.contains(value)
        }

        private func isFoundationCredential(_ name: String, root: TokenSyntax, call: FunctionCallExprSyntax) -> Bool {
            switch name {
            case "Foundation.URLCredential", "FoundationNetworking.URLCredential": break
            case "URLCredential" where importsCredentials: break
            default: return false
            }
            guard call.arguments.compactMap(\.label?.text) == ["user", "password", "persistence"],
                  call.arguments.count == 3, call.trailingClosure == nil,
                  !hiddenNames.contains(root.text), let identifier = Identifier(root) else { return false }
            for result in root.lookup(identifier) {
                if result.names.isNotEmpty {
                    return false
                }
                if case let .lookForMembers(scope) = result, let group = scope.asProtocol((any DeclGroupSyntax).self),
                   group.memberBlock.members.contains(where: { $0.decl.credentialNames.contains(root.text) }) {
                    return false
                }
            }
            return true
        }
    }
}

private extension ExprSyntax {
    var credentialPath: [TokenSyntax]? {
        if let reference = `as`(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
            return [reference.baseName]
        }
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              var path = member.base?.credentialPath else { return nil }
        path.append(member.declName.baseName)
        return path
    }
}

private extension DeclSyntax {
    var credentialNames: [String] {
        if let named = asProtocol((any NamedDeclSyntax).self) {
            return [named.name.text]
        }
        if let conditional = `as`(IfConfigDeclSyntax.self) {
            return conditional.clauses.flatMap { clause in
                clause.elements?.as(CodeBlockItemListSyntax.self)?.flatMap {
                    $0.item.as(DeclSyntax.self)?.credentialNames ?? []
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

private extension FunctionDeclSyntax {
    var credentialPath: String? {
        var names = [name.text]
        var ancestor = parent
        while let scope = ancestor {
            if scope.is(FunctionDeclSyntax.self) || scope.is(ClosureExprSyntax.self) {
                return nil
            }
            if let type = scope.as(ExtensionDeclSyntax.self) {
                names.append(type.extendedType.trimmedDescription)
            } else if scope.isProtocol((any DeclGroupSyntax).self),
                      let named = scope.asProtocol((any NamedDeclSyntax).self) {
                names.append(named.name.text)
            }
            ancestor = scope.parent
        }
        return names.reversed().joined(separator: ".")
    }
}
