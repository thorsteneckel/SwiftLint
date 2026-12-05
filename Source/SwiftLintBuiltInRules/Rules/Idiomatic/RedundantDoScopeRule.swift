import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RedundantDoScopeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_do_scope",
        name: "Redundant Do Scope",
        description: "Remove the do scope around these statements",
        rationale: """
            A standalone do can shorten the lifetime of a resource, introduce names, or schedule a defer.
            The analyzer only reports nonempty blocks containing simple control transfers or assignments of
            ordinary scalar values to unobserved locals. It checks that removing the scope type-checks.
            Labels, typed throws, catch clauses and comments can communicate a distinct purpose.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f(_ work: () -> Void) { do { defer { work() }; work() } }
            """,
            """
            func f() { do { let value = 1; print(value) } }
            """,
            """
            func f() { finished: do { break finished } }
            """,
            """
            func f(_ work: () throws -> Void) { do { try work() } catch { print(error) } }
            """,
        ]),
        triggeringExamples: #examples([
            "func f() -> Int { ↓do { return 1 } }",
            """
            func f(_ next: Int) -> Int {
                var value = 0
                ↓do { value = next }
                return value
            }
            """,
            "func f(_ values: [Int]) { for value in values { if value == 0 { ↓do { continue } }; print(value) } }",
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
        let scopes = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.scopes)
        guard scopes.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return scopes.compactMap { scope in
            guard scope.values.allSatisfy({ Self.scalarTypes.contains(types[$0] ?? "") }),
                  scope.typeChecksWithoutScope(in: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let position = scope.node.doKeyword.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private static let scalarTypes: Set<String> = [
        "Swift.Bool",
        "Swift.Character",
        "Swift.Double",
        "Swift.Float",
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.String",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
    ]

    private final class Visitor: SyntaxVisitor {
        var scopes = [Scope]()

        override func visitPost(_ node: DoStmtSyntax) {
            if let scope = Scope(node) {
                scopes.append(scope)
            }
        }
    }

    private struct Scope {
        let node: DoStmtSyntax
        var values = [ExprSyntax]()

        init?(_ node: DoStmtSyntax) {
            guard !node.hasError, node.parent?.is(CodeBlockItemSyntax.self) == true, node.throwsClause == nil,
                  node.catchClauses.isEmpty, node.body.statements.isNotEmpty,
                  !node.body.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.contains(where: \.isComment) || $0.trailingTrivia.contains(where: \.isComment)
                  }) else { return nil }
            for statement in node.body.statements {
                guard let expressions = statement.scalarOperands else { return nil }
                values.append(contentsOf: expressions)
            }
            self.node = node
        }

        func typeChecksWithoutScope(in source: String, path: URL, arguments: [String]) -> Bool {
            let bytes = source.utf8
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.endPositionBeforeTrailingTrivia.utf8Offset
            guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
                  let upper = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex)
            else { return false }
            var contents = source
            contents.replaceSubrange(lower..<upper, with: node.body.statements.description)
            return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { _, _ in true }
        }
    }
}

private extension CodeBlockItemSyntax {
    /// An empty array indicates a control transfer without scalar operands.
    var scalarOperands: [ExprSyntax]? {
        if let returned = item.as(ReturnStmtSyntax.self) {
            guard let value = returned.expression else { return [] }
            return value.isPlainValue ? [value] : nil
        }
        if let jump = item.as(BreakStmtSyntax.self) {
            return jump.label == nil ? [] : nil
        }
        if let jump = item.as(ContinueStmtSyntax.self) {
            return jump.label == nil ? [] : nil
        }
        if let thrown = item.as(ThrowStmtSyntax.self),
           thrown.expression.local?.is(FunctionParameterSyntax.self) == true {
            return []
        }
        guard let assignment = item.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self),
              let variable = assignment.leftOperand.local?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var), assignment.rightOperand.isPlainValue
        else { return nil }
        return [assignment.leftOperand, assignment.rightOperand]
    }
}

private extension ExprSyntax {
    var isPlainValue: Bool {
        local != nil || `is`(IntegerLiteralExprSyntax.self) || `is`(FloatLiteralExprSyntax.self) ||
            `is`(BooleanLiteralExprSyntax.self) || `as`(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
    }

    var local: Syntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let found = names.first?.syntax else { return nil }
                if let parameter = found.as(FunctionParameterSyntax.self), parameter.attributes.isEmpty,
                   !parameter.type.is(AttributedTypeSyntax.self) {
                    return Syntax(parameter)
                }
                guard let binding = found.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                      binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      variable.modifiers.isEmpty, variable.attributes.isEmpty,
                      let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
                      scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) else { return nil }
                return Syntax(variable)
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}
