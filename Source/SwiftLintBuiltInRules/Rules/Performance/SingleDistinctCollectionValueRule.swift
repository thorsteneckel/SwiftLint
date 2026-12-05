import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SingleDistinctCollectionValueRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_distinct_collection_value",
        name: "Single Distinct Collection Value",
        description: "Use the first element and allSatisfy to check for exactly one distinct value",
        rationale: """
            Constructing a Set hashes every element and stores every distinct value. For an immutable standard
            array of reflexive scalar values, use values.first.map { first in values.dropFirst().allSatisfy {
            $0 == first } } ?? false. An empty collection returns false and a difference stops the search early.
            The analyzer checks the proposed calls in context. Floating-point elements and custom equality or
            hashing are excluded.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Double]) -> Bool { Set(a).count == 1 }",
            "func f(_ a: [Int]) -> Bool { Set(a).count == 2 }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) -> Bool { ↓Set(a).count == 1 }",
            "func f(_ a: ArraySlice<String>) -> Bool { 1 == ↓Set(a).count }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(file: file, path: path, arguments: compilerArguments, types: types),
                  candidate.verifiesReplacement(bytes, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.set.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension SingleDistinctCollectionValueRule {
    struct Candidate {
        let comparison: InfixOperatorExprSyntax
        let equal: TokenSyntax
        let count: TokenSyntax
        let set: FunctionCallExprSyntax
        let constructor: TokenSyntax
        let collection: DeclReferenceExprSyntax

        init?(_ comparison: InfixOperatorExprSyntax) {
            guard let equal = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  equal.text == "==" else { return nil }
            let member: MemberAccessExprSyntax?
            if comparison.leftOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "1" {
                member = comparison.rightOperand.as(MemberAccessExprSyntax.self)
            } else if comparison.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "1" {
                member = comparison.leftOperand.as(MemberAccessExprSyntax.self)
            } else {
                return nil
            }
            guard let member, member.declName.baseName.text == "count",
                  let set = member.base?.as(FunctionCallExprSyntax.self), set.trailingClosure == nil,
                  let constructor = set.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  constructor.text == "Set", let argument = set.arguments.onlyElement, argument.label == nil,
                  let collection = argument.expression.as(DeclReferenceExprSyntax.self) else { return nil }
            self.comparison = comparison
            self.equal = equal
            count = member.declName.baseName
            self.set = set
            self.constructor = constructor
            self.collection = collection
        }

        func matches(file: SwiftLintFile, path: URL, arguments: [String], types: SourceKitExpressionTypes) -> Bool {
            guard let result = types[set], let scalar = Self.elements.first(where: { result == "Swift.Set<\($0)>" }),
                  let array = types[collection],
                  ["Array", "ContiguousArray", "ArraySlice"].contains(where: { array == "Swift.\($0)<\(scalar)>" }),
                  types[comparison] == "Swift.Bool",
                  collection.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
                  count.refersToStandardLibrarySymbol(named: "count", in: path, compilerArguments: arguments),
                  equal.refersToStandardLibrarySymbol(named: "==(_:_:)", in: path, compilerArguments: arguments)
            else { return false }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(constructor.positionAfterSkippingLeadingTrivia),
                arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled() else { return false }
            let symbol = SourceKittenDictionary(info)
            return symbol.symbolIdentifier == "s:Sh" &&
                symbol.secondarySymbols.contains { $0.symbolIdentifier == "s:ShyShyxGqd__nc7ElementQyd__RszSTRd__lufc" }
        }

        func verifiesReplacement(_ bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = comparison.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = comparison.endPositionBeforeTrailingTrivia.utf8Offset
            guard end <= bytes.count else { return false }
            let name = collection.trimmedDescription
            let parameter = name == "firstValue" || name == "`firstValue`" ? "otherValue" : "firstValue"
            var replacement = "(" + name + "."
            var operations = [(Int, String)]()
            func append(_ spelling: String, _ symbol: String, _ suffix: String) {
                operations.append((start + replacement.utf8.count, symbol))
                replacement += spelling + suffix
            }
            append("first", "first", ".")
            append("map", "map(_:)", " { \(parameter) in \(name).")
            append("dropFirst", "dropFirst(_:)", "().")
            append("allSatisfy", "allSatisfy(_:)", " { $0 ")
            append("==", "==(_:_:)", " \(parameter) } } ")
            append("??", "??(_:_:)", " false)")
            var revised = bytes
            revised.replaceSubrange(start..<end, with: replacement.utf8)
            guard let source = String(bytes: revised, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { url, args in
                operations.allSatisfy { offset, expected in
                    let token = TokenSyntax.identifier("", leadingTrivia: .spaces(offset))
                    return token.refersToStandardLibrarySymbol(named: expected, in: url, compilerArguments: args)
                }
            }
        }

        private static let elements = Set([
            "String",
            "Substring",
            "Character",
            "Bool",
            "Int",
            "UInt",
            "Int8",
            "UInt8",
            "Int16",
            "UInt16",
            "Int32",
            "UInt32",
            "Int64",
            "UInt64",
            "Int128",
            "UInt128",
        ].map { "Swift.\($0)" })
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
