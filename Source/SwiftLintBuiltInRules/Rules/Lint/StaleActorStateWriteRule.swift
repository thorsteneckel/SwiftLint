import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct StaleActorStateWriteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "stale_actor_state_write",
        name: "Stale Actor State Write",
        description: "Recheck actor state before overwriting it with a value captured before an await",
        rationale: """
            Another operation can enter an actor while an async call is suspended. A write calculated
            from an earlier read can overwrite that operation's update. Read current state after the
            suspension, validate the original state, or define the intended merge explicitly.

            The rule follows a straight-line read, async call and write of the same stored actor property.
            It checks scalar value snapshots and simple arithmetic. Version checks, compound updates,
            computed properties, immutable snapshots used for reporting and other instances are excluded.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            actor Counter {
                var value = 0
                func update() async { await Task.yield(); value += 1 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            actor Counter {
                var value = 0
                func update() async { let previous = value; await Task.yield(); ↓value = previous + 1 }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let context = Context(path: path, arguments: compilerArguments, fields: visitor.fields,
                              types: SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments),
                              parameters: visitor.parameters)
        return visitor.candidates.compactMap { candidate in
            guard context.isStale(candidate) else { return nil }
            let location = Location(file: file, position: candidate.written.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private struct Candidate {
        let captured: TokenSyntax
        let source: ExprSyntax
        let read: TokenSyntax
        let suspension: FunctionCallExprSyntax
        let written: TokenSyntax
        let result: ExprSyntax

        init?(_ first: CodeBlockItemSyntax, _ middle: CodeBlockItemSyntax, _ last: CodeBlockItemSyntax) {
            guard let declaration = first.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                  declaration.bindingSpecifier.tokenKind == .keyword(.let),
                  let binding = declaration.bindings.onlyElement,
                  let captured = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let source = binding.initializer?.value, let read = Self.field(source),
                  let suspension = Self.awaitedCall(middle),
                  let assignment = last.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  let written = Self.field(assignment.leftOperand), written.text == read.text else { return nil }
            self.captured = captured
            self.source = source
            self.read = read
            self.suspension = suspension
            self.written = written
            result = assignment.rightOperand
        }

        private static func field(_ expression: ExprSyntax) -> TokenSyntax? {
            if let name = expression.as(DeclReferenceExprSyntax.self) {
                return name.baseName
            }
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
            else { return nil }
            return member.declName.baseName
        }

        private static func awaitedCall(_ item: CodeBlockItemSyntax) -> FunctionCallExprSyntax? {
            let expression: ExprSyntax?
            if let binding = item.item.as(VariableDeclSyntax.self)?.bindings.onlyElement {
                expression = binding.initializer?.value
            } else if let assignment = item.item.as(InfixOperatorExprSyntax.self),
                      assignment.operator.is(AssignmentExprSyntax.self),
                      assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
                expression = assignment.rightOperand
            } else {
                expression = item.item.as(ExprSyntax.self)
            }
            let attempt = expression?.as(TryExprSyntax.self)?.expression ?? expression
            return attempt?.as(AwaitExprSyntax.self)?.expression.as(FunctionCallExprSyntax.self)
        }
    }

    private struct Context {
        let path: URL
        let arguments: [String]
        let fields: Set<Int>
        let types: SourceKitExpressionTypes
        let parameters: Set<Int>

        func isStale(_ candidate: Candidate) -> Bool {
            guard let read = declaration(candidate.read), fields.contains(read),
                  declaration(candidate.written) == read, let type = types[candidate.source],
                  Self.scalarTypes.contains(type), isAsync(candidate.suspension) else { return false }
            let snapshot = candidate.captured.positionAfterSkippingLeadingTrivia.utf8Offset
            if isSnapshot(candidate.result, offset: snapshot) {
                return true
            }
            guard let calculation = candidate.result.as(InfixOperatorExprSyntax.self),
                  let token = calculation.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["+", "-", "*", "&+", "&-", "&*"].contains(token.text),
                  ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components.first == "Swift"
            else { return false }
            let left = calculation.leftOperand
            let right = calculation.rightOperand
            return (isSnapshot(left, offset: snapshot) && isIndependentOperand(right)) ||
                (isSnapshot(right, offset: snapshot) && isIndependentOperand(left))
        }

        private static let scalarTypes: Set<String> = [
            "Swift.Bool",
            "Swift.String",
            "Swift.Float",
            "Swift.Double",
            "Swift.Int",
            "Swift.UInt",
            "Swift.Int8",
            "Swift.Int16",
            "Swift.Int32",
            "Swift.Int64",
            "Swift.UInt8",
            "Swift.UInt16",
            "Swift.UInt32",
            "Swift.UInt64",
            "Swift.Int128",
            "Swift.UInt128",
        ]

        private func isAsync(_ call: FunctionCallExprSyntax) -> Bool {
            guard let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let symbol = ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments),
                  let text = symbol.declarationText else { return false }
            let tree = Parser.parse(source: "struct Container {\n" + text + "\n}")
            let declaration = tree.statements.first?.item.as(StructDeclSyntax.self)?.memberBlock.members.first?.decl
            return declaration?.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.asyncSpecifier != nil
        }

        private func isSnapshot(_ expression: ExprSyntax, offset: Int) -> Bool {
            guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
            return declaration(name) == offset
        }

        private func isIndependentOperand(_ expression: ExprSyntax) -> Bool {
            if expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) {
                return true
            }
            if expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil {
                return true
            }
            guard let token = expression.as(DeclReferenceExprSyntax.self)?.baseName, let offset = declaration(token)
            else { return false }
            return parameters.contains(offset)
        }

        private func declaration(_ token: TokenSyntax) -> Int? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(),
                  path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  let offset = info["key.offset"] as? Int64 else { return nil }
            return Int(offset)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var fields = Set<Int>()
        var parameters = Set<Int>()
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionParameterSyntax) {
            let name = node.secondName ?? node.firstName
            parameters.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.bindingSpecifier.tokenKind == .keyword(.var), node.attributes.isEmpty,
                  node.parent?.parent?.parent?.parent?.is(ActorDeclSyntax.self) == true,
                  !node.modifiers.contains(where: { ["static", "nonisolated"].contains($0.name.text) }) else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                    fields.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            }
        }

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            let items = Array(node)
            for index in items.indices.dropFirst(2) {
                if let candidate = Candidate(items[index - 2], items[index - 1], items[index]) {
                    candidates.append(candidate)
                }
            }
        }
    }
}
