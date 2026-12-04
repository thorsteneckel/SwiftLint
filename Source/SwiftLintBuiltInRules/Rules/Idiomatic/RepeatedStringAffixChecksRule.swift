import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RepeatedStringAffixChecksRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "repeated_string_affix_checks",
        name: "Repeated String Affix Checks",
        description: "Use a named list for four or more literal prefix or suffix alternatives on the same string",
        rationale: """
            A named list makes a long set of alternatives easier to maintain. Use contains(where:) with the same
            hasPrefix or hasSuffix method to preserve case, Unicode matching and short-circuit evaluation. This rule
            checks native Swift String calls on one immutable binding and skips short lists, empty affixes, duplicate
            literals, interpolations, and custom operators or collection methods.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func matches(_ name: String) -> Bool { name.hasPrefix("com.") || name.hasPrefix("org.") }
            """,
            """
            func matches(_ name: String) -> Bool {
                let extensions = [".png", ".jpg", ".gif", ".webp"]
                return extensions.contains { name.hasSuffix($0) }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func matches(_ name: String) -> Bool {
                name.↓hasPrefix("com.") || name.hasPrefix("org.") ||
                    name.hasPrefix("net.") || name.hasPrefix("edu.")
            }
            """,
            """
            func matches(_ input: String) -> Bool {
                let name = input
                return name.↓hasSuffix(".png") || name.hasSuffix(".jpg") ||
                    name.hasSuffix(".gif") || name.hasSuffix(".webp")
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.sites.compactMap { site in
            guard site.preserves(bindings: visitor.bindings, types: types, file: file, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: site.first.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var bindings = Set<Int>()

        override func visitPost(_ node: FunctionParameterSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty, !node.type.is(AttributedTypeSyntax.self)
            else { return }
            bindings.insert((node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty, node.bindingSpecifier.text == "let",
                  node.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?.is(CodeBlockSyntax.self) == true
            else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                    bindings.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            }
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard node.orToken != nil, node.parent?.as(InfixOperatorExprSyntax.self)?.orToken == nil else { return }
            if let site = Site(node) { sites.append(site) }
        }
    }
}

private struct Match {
    let source: DeclReferenceExprSyntax
    let method: TokenSyntax
    let literal: StringLiteralExprSyntax
    let value: String

    init?(_ expression: ExprSyntax) {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["hasPrefix", "hasSuffix"].contains(member.declName.baseName.text),
              let source = member.base?.as(DeclReferenceExprSyntax.self),
              let argument = call.arguments.onlyElement, argument.label == nil,
              let literal = argument.expression.as(StringLiteralExprSyntax.self),
              let value = literal.representedLiteralValue, !value.isEmpty else { return nil }
        self.source = source
        method = member.declName.baseName
        self.literal = literal
        self.value = value
    }
}

private struct Site {
    let expression: InfixOperatorExprSyntax
    let first: Match
    let checks: [Match]
    let operators: [TokenSyntax]

    init?(_ expression: InfixOperatorExprSyntax) {
        var pending = [ExprSyntax(expression)]
        var matches = [Match]()
        var operators = [TokenSyntax]()
        while let operand = pending.popLast() {
            if let operation = operand.as(InfixOperatorExprSyntax.self), let token = operation.orToken {
                operators.append(token)
                pending.append(operation.rightOperand)
                pending.append(operation.leftOperand)
            } else if let match = Match(operand) {
                matches.append(match)
            } else {
                return nil
            }
        }
        guard matches.count >= 4, let first = matches.first, Set(matches.map(\.value)).count == matches.count,
              matches.allSatisfy({ match in
                  match.method.text == first.method.text && match.source.baseName.text == first.source.baseName.text
              })
        else { return nil }
        self.expression = expression
        self.first = first
        checks = matches
        self.operators = operators
    }

    func preserves(
        bindings: Set<Int>, types: SourceKitExpressionTypes, file: SwiftLintFile, arguments: [String]
    ) -> Bool {
        guard let path = file.path, types[first.source] == "Swift.String",
              let binder = path.localBinding(at: first.source.positionAfterSkippingLeadingTrivia.utf8Offset,
                                             arguments: arguments), bindings.contains(binder),
              operators.allSatisfy({
                  $0.refersToStandardLibrarySymbol(named: "||(_:_:)", in: path, compilerArguments: arguments)
              }),
              checks.allSatisfy({ match in
                  types[match.literal] == "Swift.String" &&
                      match.method.refersToStandardLibrarySymbol(named: match.method.text + "(_:)", in: path,
                                                                 compilerArguments: arguments)
              }) else { return false }
        return keepsContainsSemantics(file: file, path: path, arguments: arguments)
    }

    private func keepsContainsSemantics(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let array = "[" + checks.map(\.literal.trimmedDescription).joined(separator: ", ") + "]"
        let prefix = array + ".contains(where: { " + first.source.baseName.text + "."
        let replacement = prefix + first.method.text + "($0) })"
        var contents = file.contents
        let bytes = contents.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: expression.endPositionBeforeTrailingTrivia.utf8Offset,
                                      limitedBy: bytes.endIndex) else { return false }
        contents.replaceSubrange(lower..<upper, with: replacement)
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let contains = start + array.utf8.count + 1
            let test = start + prefix.utf8.count
            return virtual.isSwiftMethod("contains(where:)", at: contains, arguments: inputs) &&
                virtual.isSwiftMethod(first.method.text + "(_:)", at: test, arguments: inputs)
        }
    }
}

private extension InfixOperatorExprSyntax {
    var orToken: TokenSyntax? {
        guard let token = `operator`.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "||" else { return nil }
        return token
    }
}

private extension URL {
    func localBinding(at offset: Int, arguments: [String]) -> Int? {
        guard let data = cursor(at: offset, arguments: arguments),
              data["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              let source = data["key.filepath"] as? String, source == filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == resolvingSymlinksInPath(),
              let declaration = data["key.offset"] as? Int64 else { return nil }
        return Int(declaration)
    }

    func isSwiftMethod(_ name: String, at offset: Int, arguments: [String]) -> Bool {
        guard let data = cursor(at: offset, arguments: arguments) else { return false }
        return data["key.is_system"]?.isEqualTo(true) == true && data["key.modulename"]?.isEqualTo("Swift") == true &&
            data["key.name"]?.isEqualTo(name) == true
    }

    private func cursor(at offset: Int, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        ).sendIfNotDisabled()
    }
}
