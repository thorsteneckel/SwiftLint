import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ConditionalSelfAssignmentBranchRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "conditional_self_assignment_branch",
        name: "Conditional Self-Assignment Branch",
        description: "This branch assigns a local variable its current value",
        rationale: """
            An assignment whose conditional result is the same local variable on one path can express the actual
            update more directly. Preserve the evaluation of the condition and of the other branches when editing.
            The analyzer checks the identity of uncaptured local Boolean, integer and floating-point variables.
            It skips storage with observers, property wrappers or uses that could pass the variable by reference.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ b: Bool) -> Int { var x = 1; x = b ? 2 : 3; return x }",
            "func f(_ b: Bool, _ x: inout Int) { x = b ? x : 1 }",
            "func f(_ b: Bool) -> Int { var x = 1 { didSet { print(x) } }; x = b ? x : 2; return x }",
            "func f(_ b: Bool) -> Int { var x = 1; let read = { x }; x = b ? x : 2; return read() }",
            "func f(_ n: Int?) -> Int { var x = 1; x = if let x = n { x } else { 2 }; return x }",
            "final class Box { var x = 0; func f(_ b: Bool) { x = b ? x : 1 } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ b: Bool) -> Int { var x = 1; x = b ? ↓x : 2; return x }",
            "func f(_ test: () -> Bool) -> Int { var x = 1; x = if test() { 2 } else { ↓x }; return x }",
            "func f(_ b: Bool) -> Bool { var x = true; x = switch b { case true: ↓x; case false: false }; return x }",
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
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var eligible = [AbsolutePosition: Bool]()
        return visitor.candidates.flatMap { candidate -> [StyleViolation] in
            guard let type = types[candidate.target], Self.scalarTypes.contains(type),
                  let symbol = LocalSymbol(candidate.target, file: path, arguments: compilerArguments)
            else { return [] }
            if eligible[symbol.position] == nil {
                let token = tree.token(at: symbol.position)
                eligible[symbol.position] = token?.isOrdinaryLocal(in: visitor.allowedUses) == true
            }
            guard eligible[symbol.position] == true else { return [] }
            return candidate.branches.compactMap { branch in
                guard LocalSymbol(branch, file: path, arguments: compilerArguments) == symbol else { return nil }
                let location = Location(file: file, position: branch.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private static let scalarTypes: Set<String> = [
        "Swift.Bool",
        "Swift.Int",
        "Swift.UInt",
        "Swift.Int8",
        "Swift.UInt8",
        "Swift.Int16",
        "Swift.UInt16",
        "Swift.Int32",
        "Swift.UInt32",
        "Swift.Int64",
        "Swift.UInt64",
        "Swift.Int128",
        "Swift.UInt128",
        "Swift.Float16",
        "Swift.Float",
        "Swift.Double",
        "Swift.Float80",
    ]

    private struct LocalSymbol: Equatable {
        let position: AbsolutePosition
        let usr: String

        init?(_ reference: DeclReferenceExprSyntax, file: URL, arguments: [String]) {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: file.filepath, offset: ByteCount(reference.positionAfterSkippingLeadingTrivia.utf8Offset),
                arguments: arguments
            )
            guard let response = try? request.sendIfNotDisabled(),
                  response["key.kind"] as? String == "source.lang.swift.ref.var.local",
                  file.matchesSourceKitFilePath(response["key.filepath"] as? String),
                  let offset = response["key.offset"] as? Int64,
                  let usr = response["key.usr"] as? String, usr.isNotEmpty else { return nil }
            position = AbsolutePosition(utf8Offset: Int(offset))
            self.usr = usr
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [(target: DeclReferenceExprSyntax, branches: [DeclReferenceExprSyntax])]()
        var allowedUses = Set<AbsolutePosition>()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard node.operator.is(AssignmentExprSyntax.self),
                  let target = node.leftOperand.as(DeclReferenceExprSyntax.self) else { return }
            allowedUses.insert(target.positionAfterSkippingLeadingTrivia)
            let name = Identifier(target.baseName)
            let branches = node.rightOperand.branchReferences.filter { Identifier($0.baseName) == name }
            guard !branches.isEmpty else { return }
            allowedUses.formUnion(branches.map(\.positionAfterSkippingLeadingTrivia))
            candidates.append((target, branches))
        }
    }
}

private extension ExprSyntax {
    var branchReferences: [DeclReferenceExprSyntax] {
        if let ternary = `as`(TernaryExprSyntax.self) {
            return [ternary.thenExpression, ternary.elseExpression].flatMap(\.branchValues)
        }
        if let conditional = `as`(IfExprSyntax.self) {
            switch conditional.elseBody {
            case let .codeBlock(block): return conditional.body.statements.branchValues + block.statements.branchValues
            case let .ifExpr(next): return conditional.body.statements.branchValues + ExprSyntax(next).branchReferences
            default: return []
            }
        }
        if let selection = `as`(SwitchExprSyntax.self), selection.cases.allSatisfy({ $0.is(SwitchCaseSyntax.self) }) {
            return selection.cases.compactMap { $0.as(SwitchCaseSyntax.self) }.flatMap(\.statements.branchValues)
        }
        return []
    }

    var branchValues: [DeclReferenceExprSyntax] {
        if let reference = `as`(DeclReferenceExprSyntax.self) {
            return [reference]
        }
        return branchReferences
    }
}

private extension CodeBlockItemListSyntax {
    var branchValues: [DeclReferenceExprSyntax] {
        onlyElement?.item.as(ExprSyntax.self)?.branchValues ?? []
    }
}

private extension TokenSyntax {
    func isOrdinaryLocal(in allowedUses: Set<AbsolutePosition>) -> Bool {
        guard let identifier = Identifier(self),
              let binding = parent?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var), variable.attributes.isEmpty,
              variable.modifiers.isEmpty, variable.parent?.is(CodeBlockItemSyntax.self) == true,
              let function = enclosingFunction, !function.hasError else { return false }
        return function.tokens(viewMode: .sourceAccurate).allSatisfy { token in
            if [.pound, .atSign].contains(token.tokenKind) {
                return false
            }
            guard Identifier(token) == identifier, token.id != id else { return true }
            guard token.enclosingFunction?.id == function.id else { return false }
            if allowedUses.contains(token.positionAfterSkippingLeadingTrivia) {
                return true
            }
            guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
            return reference.parent?.is(ReturnStmtSyntax.self) == true
        }
    }

    var enclosingFunction: FunctionDeclSyntax? {
        var node = parent
        while let ancestor = node {
            switch ancestor.kind {
            case .functionDecl: return ancestor.as(FunctionDeclSyntax.self)
            case .closureExpr, .accessorBlock, .initializerDecl, .deinitializerDecl, .subscriptDecl, .deferStmt:
                return nil
            case .variableDecl where ancestor.as(VariableDeclSyntax.self)?.modifiers.contains(keyword: .async) == true:
                return nil
            default: node = ancestor.parent
            }
        }
        return nil
    }
}
