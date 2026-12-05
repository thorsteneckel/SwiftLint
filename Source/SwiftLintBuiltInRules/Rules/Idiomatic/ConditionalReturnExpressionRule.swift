import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ConditionalReturnExpressionRule: AnalyzerRule {
    var configuration = ConditionalReturnExpressionConfiguration()

    static let description = RuleDescription(
        identifier: "conditional_return_expression",
        name: "Conditional Return Expression",
        description: "Return the selected value using a conditional expression",
        rationale: """
            A function can express a two-way choice between input values with one return. Use a short
            ternary expression within max_ternary_length or an if expression for longer choices. The analyzer
            type-checks the proposed return with the project's compiler arguments and compares the types of its
            operands, parameter references and standard-library operators. It also recognizes calls through
            function parameters and same-file functions with explicit arguments. Builders, overrides, protocol
            witnesses, nested choices and branches with
            additional statements are excluded.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ flag: Bool, _ a: Int, _ b: Int) -> Int { flag ? a : b }",
            "func f(_ flag: Bool, _ a: Int) -> Int { if flag { print(a); return a }; return 0 }",
        ]),
        triggeringExamples: #examples([
            "func f(_ flag: Bool, _ a: Int, _ b: Int) -> Int { ↓if flag { return a } else { return b } }",
            """
            func f(_ flag: Bool, _ first: () -> Int, _ second: () -> Int) -> Int {
                ↓if flag { return first() } else { return second() }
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
        guard visitor.choices.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let context = ReturnChoiceOperand.Context(
            path: path, arguments: compilerArguments, functions: visitor.functions
        )
        let bytes = Array(file.contents.utf8)
        return visitor.choices.compactMap { choice in
            guard let reason = choice.reason(in: context, bytes: bytes, limit: configuration.maxTernaryLength)
            else { return nil }
            let location = Location(file: file, position: choice.node.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severityConfiguration.severity,
                location: location, reason: reason
            )
        }
    }

    private final class Visitor: SyntaxVisitor {
        var choices = [ReturnChoice]()
        var functions = Set<Int>()

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, node.attributes.isEmpty,
                  node.signature.parameterClause.parameters.allSatisfy({ $0.defaultValue == nil && $0.ellipsis == nil })
            else { return }
            functions.insert(node.name.positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        override func visitPost(_ node: IfExprSyntax) {
            if let choice = ReturnChoice(node) {
                choices.append(choice)
            }
        }
    }
}

private struct ReturnChoice {
    let node: IfExprSyntax
    let operands: [ReturnChoiceOperand]
    let parameters: Set<Int>
    let methodName: TokenSyntax?

    init?(_ node: IfExprSyntax) {
        guard let statement = node.parent?.as(ExpressionStmtSyntax.self),
              let list = statement.parent?.parent?.as(CodeBlockItemListSyntax.self),
              let function = list.parent?.parent?.as(FunctionDeclSyntax.self), function.attributes.isEmpty,
              let container = function.parent?.parent?.parent,
              let condition = node.conditions.onlyElement?.condition.as(ExprSyntax.self),
              let success = node.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression,
              let alternative = node.elseBody?.as(CodeBlockSyntax.self),
              let failure = alternative.statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression,
              success.trimmedDescription != failure.trimmedDescription, !node.hasError,
              !node.tokens(viewMode: .sourceAccurate).contains(where: {
                  $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
              }) else { return nil }
        if container.is(SourceFileSyntax.self) {
            methodName = nil
        } else {
            guard container.is(MemberBlockSyntax.self), let owner = container.parent,
                  owner.is(StructDeclSyntax.self) || owner.is(ClassDeclSyntax.self) ||
                    owner.is(EnumDeclSyntax.self) || owner.is(ActorDeclSyntax.self),
                  owner.asProtocol((any DeclGroupSyntax).self)?.attributes.isEmpty == true,
                  owner.parent?.parent?.parent?.is(SourceFileSyntax.self) == true else { return nil }
            methodName = function.name
        }
        let operands = [condition, success, failure].compactMap(ReturnChoiceOperand.init)
        guard operands.count == 3, operands.dropFirst().contains(where: { !$0.references.isEmpty }) else { return nil }
        self.node = node
        self.operands = operands
        parameters = Set(function.signature.parameterClause.parameters.map {
            ($0.secondName ?? $0.firstName).positionAfterSkippingLeadingTrivia.utf8Offset
        })
    }

    func reason(in context: ReturnChoiceOperand.Context, bytes: [UInt8], limit: Int) -> String? {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        guard isOrdinaryDeclaration(path: context.path, arguments: context.arguments),
              context.types[operands[0].root] == "Swift.Bool",
              operands.dropFirst().allSatisfy({ operand in
                  guard let type = context.types[operand.root] else { return false }
                  return !["()", "Swift.Void", "Swift.Never"].contains(type)
              }) else { return nil }
        let ternary = render(ternary: true)
        let short = ternary.text.count <= limit && !ternary.text.contains(where: \.isNewline)
        guard short || SwiftVersion.current >= .fiveDotNine else { return nil }
        let selected = short ? ternary : render(ternary: false)
        let replacement = bytes[..<start] + selected.text.utf8 + bytes[end...]
        guard let content = String(bytes: replacement, encoding: .utf8) else { return nil }
        let original = operands.compactMap {
            $0.signature(in: context, parameters: parameters, shift: 0)
        }
        guard original.count == operands.count,
              context.path.withTypeCheckedBuffer(contents: content, compilerArguments: context.arguments, check: {
                  let updated = ReturnChoiceOperand.Context(path: $0, arguments: $1)
                  return operands.indices.allSatisfy { index in
                      let operand = operands[index]
                      let previous = operand.root.positionAfterSkippingLeadingTrivia.utf8Offset
                      let shift = start + selected.starts[index] - previous
                      return operand.signature(in: updated, parameters: parameters, shift: shift) == original[index]
                  }
              }) else { return nil }
        return short ? "Return this short value choice with a ternary expression" :
            "Return this value choice with an if expression"
    }

    private func isOrdinaryDeclaration(path: URL, arguments: [String]) -> Bool {
        guard let methodName else { return true }
        let query = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(methodName.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? query.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let kind = info["key.kind"] as? String, kind.hasPrefix("source.lang.swift.decl.function.method.")
        else { return false }
        guard let overrides = info["key.overrides"] else { return true }
        return (overrides as? [[String: any SourceKitRepresentable]])?.isEmpty == true
    }

    private func render(ternary: Bool) -> (text: String, starts: [Int]) {
        let prefixes = ternary ? ["return ", " ? ", " : "] : ["return if ", " { ", " } else { "]
        var text = ""
        var starts = [Int]()
        for (prefix, operand) in zip(prefixes, operands) {
            text += prefix
            let group = ternary && (operand.root.is(InfixOperatorExprSyntax.self) ||
                operand.root.is(TryExprSyntax.self) || operand.root.is(AwaitExprSyntax.self))
            if group {
                text += "("
            }
            starts.append(text.utf8.count)
            text += operand.root.trimmedDescription
            if group {
                text += ")"
            }
        }
        return (text + (ternary ? "" : " }"), starts)
    }
}
