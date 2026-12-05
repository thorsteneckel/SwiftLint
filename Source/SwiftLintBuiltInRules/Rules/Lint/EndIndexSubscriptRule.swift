import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct EndIndexSubscriptRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "end_index_subscript",
        name: "End Index Subscript",
        description: "Do not use a collection's past-the-end index to read an element",
        rationale: """
            An element subscript and a slice have different index requirements. A slice may end at endIndex,
            but an element subscript cannot use the same collection's end marker. The analyzer resolves both
            Collection requirements and checks the receiver declaration. For immutable standard value collections
            it can also follow a local constant holding the end index. No integer index or zero start is assumed.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) { print(a[a.startIndex..<a.endIndex]) }",
            "func f(_ d: [String: Int]) { print(d[\"endIndex\"] as Any) }",
        ]),
        triggeringExamples: #examples([
            "func f<C: Collection>(_ c: C) { _ = c[↓c.endIndex] }",
            "func f(_ s: ArraySlice<Int>) { let past = s.endIndex; _ = s[↓past] }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.hasEndIndex, !visitor.candidates.isEmpty else { return [] }
        let types = visitor.needsTypes
            ? SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
            : nil
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(file: file, path: path, arguments: compilerArguments,
                                    constants: visitor.constants, types: types) else { return nil }
            let location = Location(file: file, position: candidate.index.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension EndIndexSubscriptRule {
    struct Candidate {
        let collection: DeclReferenceExprSyntax
        let bracket: TokenSyntax
        let index: ExprSyntax

        init?(_ call: SubscriptCallExprSyntax) {
            guard let base = call.calledExpression.as(DeclReferenceExprSyntax.self),
                  let argument = call.arguments.onlyElement, argument.label == nil else { return nil }
            let index = argument.expression
            guard index.is(DeclReferenceExprSyntax.self) ||
                index.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "endIndex" else { return nil }
            collection = base
            bracket = call.leftSquare
            self.index = index
        }

        func matches(
            file: SwiftLintFile,
            path: URL,
            arguments: [String],
            constants: FileLocalConstants,
            types: SourceKitExpressionTypes?
        ) -> Bool {
            let member: MemberAccessExprSyntax
            let immutable = collection.baseName.refersToImmutableLocalValue(
                in: file, path: path, compilerArguments: arguments
            )
            if let direct = index.as(MemberAccessExprSyntax.self) {
                guard immutable || MutableLocalBinding(collection, file: file, path: path, arguments: arguments) != nil
                else { return false }
                member = direct
            } else {
                var visited = Set<Int>()
                guard immutable, let type = types?[collection], Self.isValueCollection(type),
                      let value = constants.value(of: index, in: path, arguments: arguments, visited: &visited),
                      let resolved = value.as(MemberAccessExprSyntax.self) else { return false }
                member = resolved
            }
            guard member.declName.baseName.text == "endIndex",
                  let source = member.base?.as(DeclReferenceExprSyntax.self),
                  let target = symbol(collection.baseName, path, arguments)?.symbolIdentifier,
                  symbol(source.baseName, path, arguments)?.symbolIdentifier == target else { return false }
            return matchesRequirement(member.declName.baseName, usr: "s:Sl8endIndex0B0Qzvp", path, arguments) &&
                matchesRequirement(bracket, usr: "s:Sly7ElementQz5IndexQzcip", path, arguments)
        }

        private static func isValueCollection(_ type: String) -> Bool {
            let exact = ["Swift.String", "Swift.Substring", "Swift.Range<Swift.Int>", "Swift.ClosedRange<Swift.Int>"]
            return exact.contains(type) ||
                ["Array", "ArraySlice", "ContiguousArray", "Dictionary", "Set"].contains {
                    type.hasPrefix("Swift.\($0)<")
                }
        }

        private func matchesRequirement(_ token: TokenSyntax, usr: String, _ path: URL, _ args: [String]) -> Bool {
            guard let info = symbol(token, path, args) else { return false }
            if info.symbolIdentifier == usr {
                return true
            }
            let requirements = info.value["key.overrides"] as? [[String: any SourceKitRepresentable]]
            return requirements?.contains { $0["key.usr"] as? String == usr } == true
        }

        private func symbol(_ token: TokenSyntax, _ path: URL, _ args: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var candidates = [Candidate]()
        var needsTypes = false
        var hasEndIndex = false

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if node.declName.baseName.text == "endIndex" {
                hasEndIndex = true
            }
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: SubscriptCallExprSyntax) {
            guard let candidate = Candidate(node) else { return }
            if candidate.index.is(DeclReferenceExprSyntax.self) {
                needsTypes = true
            }
            candidates.append(candidate)
        }
    }
}
