import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct LazyRangeMapToSetRule: AnalyzerRule {
    var configuration = LazyRangeMapToSetConfiguration()

    static let description = RuleDescription(
        identifier: "lazy_range_map_to_set",
        name: "Lazy Range Map to Set",
        description: "Avoid materializing a large array of mapped integers just to construct a set",
        rationale: """
            A standard Set initializer can consume a lazy map as it reads its sequence. Check integer ranges
            of known size with a nonthrowing identity, bitwise, or wrapping integer transformation. The default
            minimum_count is 4096 elements. The analyzer verifies the proposed lazy overload in the original
            context. The iteration order of a Set is unspecified.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "let values = Set((0..<8).map { $0 &* 2 })",
            "let values = Set((0..<8192).lazy.map { $0 &* 2 })",
        ]),
        triggeringExamples: #examples([
            "let values: Set<Int> = Set((0..<8192).↓map { $0 &* 2 })",
            "let values = Set((-4096...0).↓map { $0 })",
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
            guard candidate.count >= configuration.minimumCount,
                  candidate.matches(types, bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.mapName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension LazyRangeMapToSetRule {
    struct Candidate {
        let outer: FunctionCallExprSyntax
        let constructor: TokenSyntax
        let mapped: FunctionCallExprSyntax
        let mapName: TokenSyntax
        let range: ExprSyntax
        let rangeOperator: TokenSyntax
        let transform: ClosureExprSyntax
        let arithmetic: TokenSyntax?
        let count: Int64

        init?(_ outer: FunctionCallExprSyntax) {
            guard let constructor = outer.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  constructor.text == "Set", let arg = outer.arguments.onlyElement, arg.label == nil,
                  outer.trailingClosure == nil, let mapped = arg.expression.as(FunctionCallExprSyntax.self),
                  mapped.arguments.isEmpty, mapped.additionalTrailingClosures.isEmpty,
                  let closure = mapped.trailingClosure, closure.signature == nil,
                  let item = closure.statements.onlyElement?.item.as(ExprSyntax.self),
                  let member = mapped.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "map", let range = member.base,
                  let tuple = range.as(TupleExprSyntax.self),
                  let infix = tuple.elements.onlyElement?.expression.as(InfixOperatorExprSyntax.self),
                  let boundary = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["..<", "..."].contains(boundary.text), let lower = infix.leftOperand.signedIntegerLiteralValue,
                  let upper = infix.rightOperand.signedIntegerLiteralValue, lower <= upper else { return nil }
            let (distance, overflow) = upper.subtractingReportingOverflow(lower)
            let (count, tooLarge) = distance.addingReportingOverflow(boundary.text == "..." ? 1 : 0)
            guard !overflow, !tooLarge else { return nil }
            if let body = item.as(InfixOperatorExprSyntax.self) {
                guard body.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == "$0",
                      body.rightOperand.signedIntegerLiteralValue != nil,
                      let operation = body.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                      ["&+", "&-", "&*", "&", "|", "^"].contains(operation.text) else { return nil }
                arithmetic = operation
            } else {
                guard item.as(DeclReferenceExprSyntax.self)?.baseName.text == "$0" else { return nil }
                arithmetic = nil
            }
            self.outer = outer
            self.constructor = constructor
            self.mapped = mapped
            mapName = member.declName.baseName
            self.range = range
            rangeOperator = boundary
            transform = closure
            self.count = count
        }

        func matches(_ types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            let rangeType = rangeOperator.text == "..<" ? "Swift.Range<Swift.Int>" : "Swift.ClosedRange<Swift.Int>"
            guard types[range] == rangeType, types[mapped] == "Swift.Array<Swift.Int>",
                  types[outer] == "Swift.Set<Swift.Int>", types[transform] == "(Swift.Int) -> Swift.Int",
                  isSetInitializer(path, arguments: arguments),
                  mapName.refersToStandardLibrarySymbol(named: "map(_:)", in: path, compilerArguments: arguments),
                  selected(rangeOperator, in: path, arguments: arguments),
                  arithmetic.map({ selected($0, in: path, arguments: arguments) }) != false else { return false }
            let offset = range.endPositionBeforeTrailingTrivia.utf8Offset
            guard offset <= bytes.count else { return false }
            var preview = bytes
            preview.insert(contentsOf: ".lazy".utf8, at: offset)
            guard let source = String(bytes: preview, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { url, args in
                let revised = SourceKitExpressionTypes(file: url, compilerArguments: args)
                let lazy = TokenSyntax.identifier("lazy", leadingTrivia: .spaces(offset + 1))
                let name = shifted(mapName)
                return revised[shiftedRange(outer)] == types[outer] &&
                    revised[shiftedRange(mapped)] == "Swift.LazyMapSequence<\(rangeType), Swift.Int>" &&
                    isSetInitializer(url, arguments: args) &&
                    lazy.refersToStandardLibrarySymbol(named: "lazy", in: url, compilerArguments: args) &&
                    name.refersToStandardLibrarySymbol(named: "map(_:)", in: url, compilerArguments: args) &&
                    arithmetic.map { selected(shifted($0), in: url, arguments: args) } != false
            }
        }

        private func shifted(_ token: TokenSyntax) -> TokenSyntax {
            token.detached.with(\.leadingTrivia, .spaces(token.positionAfterSkippingLeadingTrivia.utf8Offset + 5))
        }

        private func shiftedRange(_ expr: some ExprSyntaxProtocol) -> Range<Int> {
            expr.positionAfterSkippingLeadingTrivia.utf8Offset..<(expr.endPositionBeforeTrailingTrivia.utf8Offset + 5)
        }

        private func selected(_ token: TokenSyntax, in path: URL, arguments: [String]) -> Bool {
            token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path, compilerArguments: arguments)
        }

        private func isSetInitializer(_ path: URL, arguments: [String]) -> Bool {
            let offset = ByteCount(constructor.positionAfterSkippingLeadingTrivia)
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: offset, arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled() else { return false }
            let symbol = SourceKittenDictionary(info)
            return symbol.symbolIdentifier == "s:Sh" &&
                symbol.secondarySymbols.contains { $0.symbolIdentifier == "s:ShyShyxGqd__nc7ElementQyd__RszSTRd__lufc" }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
