import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct InPlaceArrayReverseRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "in_place_array_reverse",
        name: "In-Place Array Reverse",
        description: "Use reverse() when a plain local array is assigned its own reversed elements",
        rationale: """
            Mutating a local array can reuse its storage. Assigning a reversed copy to a different variable
            intentionally keeps the original element order. The analyzer verifies the standard-library operations
            and skips observed bindings and scopes that explicitly manage capacity or access buffers.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func copy(_ values: [Int]) -> [Int] { values.reversed() }",
            "struct Box { var values: [Int]; mutating func update() { values = values.reversed() } }",
        ]),
        triggeringExamples: #examples([
            "func update() { var values = [1, 2]; ↓values = values.reversed() }",
            "func update() { var values = [1, 2]; ↓values = Array(values.reversed()) }",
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
        let finder = ReversalVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let constructors = finder.candidates.contains { $0.initializer != nil }
            ? StandardArrayInitializers.positions(in: file, path: path, compilerArguments: compilerArguments)
            : []
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.initializer.map(constructors.contains) != false,
                  candidate.matches(types: types, file: file, path: path, arguments: compilerArguments),
                  candidate.resolvesReverse(bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let position = candidate.assignment.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private struct ArrayReversal {
    let assignment: InfixOperatorExprSyntax
    let target: DeclReferenceExprSyntax
    let base: DeclReferenceExprSyntax
    let reversed: TokenSyntax
    let initializer: AbsolutePosition?

    func matches(types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        guard let array = types[target], array.hasPrefix("Swift.Array<"), types[base] == array,
              types[assignment.rightOperand] == array, types[assignment] == "()",
              reversed.refersToStandardLibrarySymbol(named: "reversed()", in: path, compilerArguments: arguments),
              let local = localOffset(target, path: path, arguments: arguments),
              localOffset(base, path: path, arguments: arguments) == local,
              let name = file.syntaxTree.token(at: local),
              let binding = name.parent?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self),
              declaration.bindingSpecifier.tokenKind == .keyword(.var), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty else { return false }
        // Replacing a copy with mutation can preserve spare capacity or the address of a unique buffer.
        var scope = declaration.parent
        while let node = scope, !node.is(CodeBlockSyntax.self), !node.is(ClosureExprSyntax.self) { scope = node.parent }
        guard let scope else { return false }
        let storageAPIs: Set = [
            "capacity", "reserveCapacity", "withUnsafeBufferPointer", "withUnsafeMutableBufferPointer",
            "withContiguousStorageIfAvailable", "withContiguousMutableStorageIfAvailable",
            "withUnsafeBytes", "withUnsafeMutableBytes",
        ]
        return !scope.tokens(viewMode: .sourceAccurate).contains { storageAPIs.contains($0.text) }
    }

    private func localOffset(_ value: DeclReferenceExprSyntax, path: URL, arguments: [String]) -> AbsolutePosition? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(value.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let symbol = try? request.sendIfNotDisabled(),
              symbol["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              symbol["key.filepath"]?.isEqualTo(path.filepath) == true,
              let offset = symbol["key.offset"] as? Int64 else { return nil }
        return AbsolutePosition(utf8Offset: Int(offset))
    }

    func resolvesReverse(bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = assignment.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = assignment.endPositionBeforeTrailingTrivia.utf8Offset
        let replacement = target.trimmedDescription + ".reverse()"
        guard end <= bytes.count,
              let call = Parser.parse(source: replacement).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = call.detached.with(\.leadingTrivia, .spaces(start))
        guard let member = proposed.calledExpression.as(MemberAccessExprSyntax.self) else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: args)
            return revised[proposed] == "()" &&
                member.declName.baseName.refersToStandardLibrarySymbol(
                    named: "reverse()", in: file, compilerArguments: args
                )
        }
    }
}

private final class ReversalVisitor: SyntaxVisitor {
    var candidates = [ArrayReversal]()

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        guard !node.hasError, node.operator.is(AssignmentExprSyntax.self),
              let target = node.leftOperand.as(DeclReferenceExprSyntax.self),
              let call = node.rightOperand.as(FunctionCallExprSyntax.self), call.trailingClosure == nil else { return }
        let operation: FunctionCallExprSyntax
        let initializer: AbsolutePosition?
        if call.arguments.isEmpty {
            operation = call
            initializer = nil
        } else {
            guard let argument = call.arguments.onlyElement, argument.label == nil,
                  let inner = argument.expression.as(FunctionCallExprSyntax.self) else { return }
            let expression = call.calledExpression
            let callee = expression.as(GenericSpecializationExprSyntax.self)?.expression ?? expression
            initializer = callee.as(MemberAccessExprSyntax.self)?.declName.positionAfterSkippingLeadingTrivia ??
                callee.positionAfterSkippingLeadingTrivia
            operation = inner
        }
        guard operation.arguments.isEmpty, operation.trailingClosure == nil,
              let member = operation.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "reversed", let base = member.base?.as(DeclReferenceExprSyntax.self),
              target.baseName.text == base.baseName.text else { return }
        candidates.append(ArrayReversal(assignment: node, target: target, base: base,
                                        reversed: member.declName.baseName, initializer: initializer))
    }
}
