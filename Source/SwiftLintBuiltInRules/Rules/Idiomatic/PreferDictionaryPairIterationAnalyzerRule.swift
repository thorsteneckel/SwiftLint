import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

// Lint and analyze can run independently, so each rule reports its own supported calls.
// Keep the analyzer's registered type name aligned with the existing rule.
// swiftlint:disable:next type_name
struct PreferDictionaryPairIterationAnalyzerRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_dictionary_pair_iteration_analyzer",
        name: "Prefer Dictionary Pair Iteration Analyzer",
        description: "Resolve implicit Swift.zip calls when preferring dictionary pair iteration",
        rationale: """
            Resolves Swift.zip with compiler information independently of the syntax-only rule.
            Separate lint and analyze runs may report the same qualified or explicitly imported call twice.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            // Preserve this compiler-overload fixture as one literal.
            // swiftlint:disable:next line_length
            "func zip(_ a: Dictionary<Int, Int>.Keys, _ b: Dictionary<Int, Int>.Values) -> [(Int, Int)] { [] }\nfunc f(_ d: [Int: Int]) { for (k, v) in zip(d.keys, d.values) { print(k, v) } }",
            "func f(_ d: [Int: Int], _ e: [Int: Int]) { for (k, v) in zip(d.keys, e.values) { print(k, v) } }",
            "func f() { var d = [1: 2]; for (k, v) in zip(d.keys, d.values) { print(k, v) } }",
            // swiftlint:disable:next line_length
            "struct Store { let keys: [Int]; let values: [Int] }; func f(_ d: Store) { for (k, v) in zip(d.keys, d.values) { print(k, v) } }",
            "func f(_ d: [Int: Int]) { for (v, k) in zip(d.values, d.keys) { print(k, v) } }",
            // swiftlint:disable:next line_length
            "func f(_ d: [Int: Int]) { let zip: (Dictionary<Int, Int>.Keys, Dictionary<Int, Int>.Values) -> [(Int, Int)] = { _, _ in [] }; for (k, v) in zip(d.keys, d.values) { print(k, v) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ d: [Int: Int]) { for (k, v) in Swift.↓zip(d.keys, d.values) { print(k, v) } }",
            "import func Swift.zip\nfunc f(_ d: [Int: Int]) { for (k, v) in ↓zip(d.keys, d.values) { print(k, v) } }",
            // swiftlint:disable:next line_length
            "func zip<T, U>(_ a: T, _ b: U) -> [(Int, Int)] { [] }\nfunc f(_ d: [Int: Int]) { for (k, v) in ↓zip(d.keys, d.values) { print(k, v) } }",
            "func f(_ d: [Int: Int]) { for (k, v) in ↓zip(d.keys, d.values) { print(k, v) } }",
            // swiftlint:disable:next line_length
            "func other() { let zip = 1; print(zip) }\nfunc f(_ d: [Int: Int]) { for (k, v) in ↓zip(d.keys, d.values) { print(k, v) } }",
            "func f() { let d = [1: 2]; for (k, v) in ↓zip(d.keys, d.values) { print(k, v) } }",
            "func f(_ d: Dictionary<Int, Int?>) { for (k, v) in ↓zip(d.keys, d.values) { print(k, v as Any) } }",
            "func f(_ d: Dictionary<Int, Int>) { for (k, v) in Swift.↓zip(d.keys, d.values) { print(k, v) } }",
            "func f(_ d: [Int: Int]) { let copy = d; for (k, v) in ↓zip(copy.keys, copy.values) { print(k, v) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty else { return [] }
        let visitor = ImplicitZipVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        func cursorInfo(at position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            )
            return try? request.sendIfNotDisabled()
        }
        func isSwiftSymbol(_ info: [String: any SourceKitRepresentable]?) -> Bool {
            guard let info, let system = info["key.is_system"], system.isEqualTo(true) else { return false }
            return (info["key.modulename"] as? String) == "Swift"
        }
        return visitor.candidates.compactMap { candidate in
            let zip = cursorInfo(at: candidate.zip)
            let keys = cursorInfo(at: candidate.keys)
            let values = cursorInfo(at: candidate.values)
            guard isSwiftSymbol(zip), (zip?["key.name"] as? String) == "zip(_:_:)",
                  isSwiftSymbol(keys), (keys?["key.usr"] as? String)?.hasPrefix("s:SD4keys") == true,
                  isSwiftSymbol(values), (values?["key.usr"] as? String)?.hasPrefix("s:SD6values") == true
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.zip))
        }
    }
}

private final class ImplicitZipVisitor: SyntaxVisitor {
    struct Candidate {
        let zip: AbsolutePosition
        let keys: AbsolutePosition
        let values: AbsolutePosition
    }

    var candidates: [Candidate] = []

    override func visitPost(_ node: ForStmtSyntax) {
        guard node.pattern.as(TuplePatternSyntax.self)?.elements.count == 2,
              let call = node.sequence.as(FunctionCallExprSyntax.self),
              call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
              let keys = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
              let values = call.arguments.last?.expression.as(MemberAccessExprSyntax.self),
              keys.declName.baseName.text == "keys", values.declName.baseName.text == "values",
              let keyBase = keys.base?.as(DeclReferenceExprSyntax.self),
              let valueBase = values.base?.as(DeclReferenceExprSyntax.self),
              let declaration = keyBase.dictionaryIterationDeclaration,
              declaration.id == valueBase.dictionaryIterationDeclaration?.id,
              declaration.isStableLocalValue else { return }
        let zip: TokenSyntax
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self), reference.baseName.text == "zip" {
            zip = reference.baseName
        } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift",
                  member.declName.baseName.text == "zip" {
            zip = member.declName.baseName
        } else {
            return
        }
        candidates.append(Candidate(zip: zip.positionAfterSkippingLeadingTrivia,
                                    keys: keys.declName.positionAfterSkippingLeadingTrivia,
                                    values: values.declName.positionAfterSkippingLeadingTrivia))
    }
}

private extension Syntax {
    var isStableLocalValue: Bool {
        if let parameter = `as`(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
        }
        guard let pattern = `as`(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self) else { return false }
        return variable.bindingSpecifier.tokenKind == .keyword(.let) && variable.attributes.isEmpty &&
            variable.parent?.is(CodeBlockItemSyntax.self) == true
    }
}
