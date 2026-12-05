import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct LoopGuardBindingsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "loop_guard_bindings",
        name: "Loop Guard Bindings",
        description: "Use a guard with continue to unwrap these values before the loop's remaining work",
        rationale: """
            A loop with multiple optional bindings can express a skipped iteration directly. This analyzer
            checks a sole if with multiple immutable scalar bindings and a multi-statement body. It verifies
            the proposed guard and the symbols used by its conditions and body. A single filter can use for
            where. An else branch or subsequent loop work requires its original control flow.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func record(_ pairs: [(Int?, Int?)]) {
                for pair in pairs {
                    guard let left = pair.0, let right = pair.1 else { continue }
                    print(left)
                    print(right)
                }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func record(_ pairs: [(Int?, Int?)]) {
                for pair in pairs {
                    ↓if let left = pair.0, let right = pair.1 {
                        print(left)
                        print(right)
                    }
                }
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
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard finder.loops.isNotEmpty, !finder.hasColumnLiteral,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.loops.compactMap { loop in
            guard loop.supportsGuard(types: types, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: loop.branch.ifKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var loops = [GuardedIteration]()
        var hasColumnLiteral = false

        override func visitPost(_ node: ForStmtSyntax) {
            if let loop = GuardedIteration(node) {
                loops.append(loop)
            }
        }

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            if node.macroName.text == "column" {
                hasColumnLiteral = true
            }
        }
    }
}

private struct GuardedIteration {
    static let scalarTypes: Set<String> = [
        "Swift.Bool",
        "Swift.String",
        "Swift.Character",
        "Swift.Float",
        "Swift.Double",
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
    ]

    let branch: IfExprSyntax
    let declarations: [TokenSyntax]
    let references: GuardReferences

    init?(_ loop: ForStmtSyntax) {
        guard let statement = loop.body.statements.onlyElement?.item.as(ExpressionStmtSyntax.self),
              let branch = statement.expression.as(IfExprSyntax.self), branch.elseBody == nil,
              branch.conditions.count >= 2, branch.body.statements.count >= 2,
              branch.body.statements.allSatisfy({ $0.item.is(ExprSyntax.self) }) else { return nil }
        var names = [TokenSyntax]()
        for condition in branch.conditions {
            guard let binding = condition.condition.as(OptionalBindingConditionSyntax.self),
                  binding.bindingSpecifier.text == "let", let name = binding.pattern.as(IdentifierPatternSyntax.self)
            else { return nil }
            names.append(name.identifier)
        }
        let finder = GuardReferences(viewMode: .sourceAccurate)
        finder.walk(branch)
        guard !finder.hasNestedScope else { return nil }
        self.branch = branch
        declarations = names
        references = finder
    }

    func supportsGuard(types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let bindings = Set(declarations.map(\.positionAfterSkippingLeadingTrivia.utf8Offset))
        var observed = Set<Int>()
        var selections = [(Int, GuardSymbol)]()
        for reference in references.names {
            let offset = reference.baseName.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let symbol = GuardSymbol(offset: offset, path: path, arguments: arguments) else { return false }
            if let definition = symbol.localOffset, bindings.contains(definition) {
                guard let type = types[reference], Self.scalarTypes.contains(type) else { return false }
                observed.insert(definition)
            }
            selections.append((offset, symbol))
        }
        for token in references.operators {
            let offset = token.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let symbol = GuardSymbol(offset: offset, path: path, arguments: arguments) else { return false }
            selections.append((offset, symbol))
        }
        guard observed == bindings else { return false }
        let replacement = " else { continue }; "
        let keyword = branch.ifKeyword.positionAfterSkippingLeadingTrivia.utf8Offset
        let opening = branch.body.leftBrace.positionAfterSkippingLeadingTrivia.utf8Offset
        let closing = branch.body.rightBrace.positionAfterSkippingLeadingTrivia.utf8Offset
        var edited = bytes
        edited[closing] = 32
        edited.replaceSubrange(opening...opening, with: replacement.utf8)
        edited.replaceSubrange(keyword..<(keyword + 2), with: "guard".utf8)
        guard let contents = String(bytes: edited, encoding: .utf8) else { return false }
        func moved(_ offset: Int) -> Int {
            offset + (offset > keyword ? 3 : 0) + (offset > opening ? replacement.utf8.count - 1 : 0)
        }
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            selections.allSatisfy { offset, before in
                guard let after = GuardSymbol(offset: moved(offset), path: virtual, arguments: inputs)
                else { return false }
                if let definition = before.localOffset {
                    return after.localOffset == moved(definition)
                }
                return after.usr == before.usr
            }
        }
    }
}

private final class GuardReferences: SyntaxVisitor {
    var names = [DeclReferenceExprSyntax]()
    var operators = [TokenSyntax]()
    var hasNestedScope = false

    override func visitPost(_ node: DeclReferenceExprSyntax) {
        if case .identifier = node.baseName.tokenKind {
            names.append(node)
        }
    }

    override func visitPost(_ node: BinaryOperatorExprSyntax) { operators.append(node.operator) }

    override func visitPost(_ node: PrefixOperatorExprSyntax) { operators.append(node.operator) }

    override func visitPost(_ node: PostfixOperatorExprSyntax) { operators.append(node.operator) }

    override func visitPost(_: ClosureExprSyntax) { hasNestedScope = true }

    override func visitPost(_: MacroExpansionExprSyntax) { hasNestedScope = true }
}

private struct GuardSymbol {
    let usr: String
    let localOffset: Int?

    init?(offset: Int, path: URL, arguments: [String]) {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return nil }
        if let identifier = info["key.usr"] as? String {
            usr = identifier
        } else if info["key.kind"]?.isEqualTo("source.lang.swift.ref.module") == true,
                  let module = info["key.modulename"] as? String {
            usr = "module:" + module
        } else {
            return nil
        }
        if let position = info["key.offset"] as? Int64, path.matchesSourceKitFilePath(info["key.filepath"] as? String) {
            localOffset = Int(position)
        } else {
            localOffset = nil
        }
    }
}
