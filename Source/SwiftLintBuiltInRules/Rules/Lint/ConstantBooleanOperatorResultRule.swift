import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct ConstantBooleanOperatorResultRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "constant_boolean_operator_result",
        name: "Constant Boolean Operator Result",
        description: "These Boolean operands give the same result for every input",
        rationale: """
            A Boolean and its negation cannot both be true, and at least one must be true. Constants can also
            determine the result of a logical operation. The analyzer resolves immutable local inputs and checks
            the Swift standard library operators before reporting the fixed result. It skips computed properties,
            calls and user-defined overloads.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ a: Bool, _ b: Bool) -> Bool { a && !b }",
            "func f(_ a: Bool) -> Bool { true && a }",
            "func f(_ a: Bool) -> Bool { a == true }",
            "func f(_ a: inout Bool) -> Bool { a || !a }",
            "func f(_ read: () -> Bool) -> Bool { read() || !read() }",
            "func f(_ d: Double) -> Bool { d != d }",
            """
            struct Flag {
                static prefix func ! (value: Flag) -> Flag { value }
                static func && (lhs: Flag, rhs: Flag) -> Bool { .random() }
            }
            func f(_ b: Flag) -> Bool { b && !b }
            """,
            "struct Box { var b: Bool { .random() }; func f() -> Bool { b && !b } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ b: Bool) -> Bool { b ↓&& !b }",
            "func f(_ b: Bool) -> Bool { !b ↓|| b }",
            "func f(_ b: Bool) -> Bool { let value = b; return value ↓!= !value }",
            "func f(_ b: Bool) -> Bool { b ↓&& false }",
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
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.candidates)
        guard !candidates.isEmpty else { return [] }
        let diagnostics = Request.customRequest(request: [
            "key.request": UID("source.request.diagnostics"), "key.name": path.filepath,
            "key.sourcefile": path.filepath, "key.compilerargs": compilerArguments,
        ])
        guard let response = try? diagnostics.sendIfNotDisabled(),
              let entries = response["key.diagnostics"] as? [[String: any SourceKitRepresentable]],
              !entries.contains(where: { $0["key.severity"]?.isEqualTo("source.diagnostic.severity.error") == true })
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.compactMap { candidate in
            let node = candidate.node
            guard types[node] == "Swift.Bool", types[node.leftOperand] == "Swift.Bool",
                  types[node.rightOperand] == "Swift.Bool",
                  candidate.operatorToken.refersToStandardLibrarySymbol(named: candidate.operatorToken.text + "(_:_:)",
                                                                        in: path, compilerArguments: compilerArguments),
                  candidate.inputs.allSatisfy({ operand in
                      operand.negation?.refersToStandardLibrarySymbol(
                          named: "!(_:)", in: path, compilerArguments: compilerArguments
                      ) != false && operand.reference?.refersToImmutableLocalValue(
                          in: file, path: path, compilerArguments: compilerArguments
                      ) != false
                  }) else { return nil }
            let position = candidate.operatorToken.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "This Boolean expression always evaluates to '\(candidate.result)'")
        }
    }

    private enum Input: Equatable {
        case literal(Bool)
        case local(SyntaxIdentifier)
    }

    private struct Operand {
        let input: Input
        let reference: TokenSyntax?
        let negation: TokenSyntax?

        init?(_ expression: ExprSyntax) {
            var value = expression.ungrouped
            if let prefix = value.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!" {
                negation = prefix.operator
                value = prefix.expression.ungrouped
            } else {
                negation = nil
            }
            if let boolean = value.as(BooleanLiteralExprSyntax.self) {
                input = .literal(boolean.literal.tokenKind == .keyword(.true))
                reference = nil
            } else {
                guard let name = value.as(DeclReferenceExprSyntax.self)?.baseName,
                      let declaration = value.binding(for: name) else { return nil }
                input = .local(declaration)
                reference = name
            }
        }

        func value(assuming variable: Bool) -> Bool {
            let value: Bool = switch input {
            case let .literal(literal): literal
            case .local: variable
            }
            return negation == nil ? value : !value
        }
    }

    private struct Candidate {
        let node: InfixOperatorExprSyntax
        let operatorToken: TokenSyntax
        let inputs: [Operand]
        let result: Bool
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard !node.hasError, let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["&&", "||", "==", "!="].contains(token.text),
                  let left = Operand(node.leftOperand), let right = Operand(node.rightOperand) else { return }
            if case .local = left.input, case .local = right.input, left.input != right.input { return }
            let combine: (Bool, Bool) -> Bool
            switch token.text {
            case "&&": combine = { $0 && $1 }
            case "||": combine = { $0 || $1 }
            case "==", "!=":
                // The identical_operands rule already reports direct self-comparisons.
                guard left.input != right.input || (left.negation == nil) != (right.negation == nil) else { return }
                combine = token.text == "==" ? (==) : (!=)
            default: return
            }
            let result = combine(left.value(assuming: false), right.value(assuming: false))
            guard result == combine(left.value(assuming: true), right.value(assuming: true)) else { return }
            candidates.append(Candidate(node: node, operatorToken: token, inputs: [left, right], result: result))
        }
    }
}

private extension ExprSyntax {
    var ungrouped: ExprSyntax {
        guard let element = `as`(TupleExprSyntax.self)?.elements.onlyElement,
              element.label == nil, element.trailingComma == nil else { return self }
        return element.expression.ungrouped
    }

    func binding(for token: TokenSyntax) -> SyntaxIdentifier? {
        guard let name = Identifier(token) else { return nil }
        for result in lookup(name) {
            switch result {
            case let .fromScope(_, names): return names.first?.syntax.id
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}
