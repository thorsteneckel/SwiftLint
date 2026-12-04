import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct NestedMinMaxRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "nested_min_max",
        name: "Nested Min or Max",
        description: "Use a single variadic min or max call for nested comparisons of stable standard integers",
        rationale: """
            Swift's variadic minimum and maximum select the same integer as nested binary calls. The
            analyzer checks each original overload, the proposed variadic overload, and every argument's
            type. Computed values, custom comparisons, floating-point special values and distinguishable
            values that compare equal require separate consideration.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: Double, _ b: Double, _ c: Double) -> Double { min(a, min(b, c)) }",
            "func f(_ g: () -> Int) -> Int { max(1, max(g(), 3)) }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: Int, _ b: Int, _ c: Int) -> Int { ↓min(a, min(b, c)) }",
            "func f() -> Int { ↓Swift.max(Swift.max(1, 2), 3) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.calls.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        var endOfLastFinding = AbsolutePosition(utf8Offset: 0)
        return visitor.calls.compactMap { call in
            let start = call.positionAfterSkippingLeadingTrivia
            guard start >= endOfLastFinding, let candidate = Candidate(call), let type = types[call],
                  Self.integerTypes.contains(type), candidate.inputs.allSatisfy({ types[$0] == type }),
                  candidate.isStable(in: file, path: path, arguments: compilerArguments),
                  candidate.verifies(type: type, contents: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            endOfLastFinding = call.endPositionBeforeTrailingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: start))
        }
    }

    private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}

private extension NestedMinMaxRule {
    struct Candidate {
        let outer: FunctionCallExprSyntax
        let name: String
        private(set) var inputs = [ExprSyntax]()
        private var functions = [TokenSyntax]()

        init?(_ call: FunctionCallExprSyntax) {
            guard let name = Self.binaryName(call)?.text else { return nil }
            outer = call
            self.name = name
            var pending = [ExprSyntax(call)]
            while let next = pending.popLast() {
                if let nested = next.as(FunctionCallExprSyntax.self), let function = Self.binaryName(nested),
                   function.text == name {
                    functions.append(function)
                    pending.append(contentsOf: nested.arguments.reversed().map(\.expression))
                } else if next.is(IntegerLiteralExprSyntax.self) || next.is(DeclReferenceExprSyntax.self) {
                    inputs.append(next)
                } else {
                    return nil
                }
            }
            guard functions.count > 1, outer.tokens(viewMode: .sourceAccurate).allSatisfy({
                !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
            }) else { return nil }
        }

        static func binaryName(_ call: FunctionCallExprSyntax) -> TokenSyntax? {
            guard call.trailingClosure == nil, !call.hasError, call.arguments.count == 2,
                  call.arguments.allSatisfy({ $0.label == nil }),
                  let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  name.text == "min" || name.text == "max" else { return nil }
            return name
        }

        func isStable(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let binary = "s:s3\(name)yxx_xtSLRzlF"
            guard functions.allSatisfy({
                matches(binary, at: $0.positionAfterSkippingLeadingTrivia, in: path, args: arguments)
            }) else { return false }
            return inputs.compactMap { $0.as(DeclReferenceExprSyntax.self)?.baseName }.allSatisfy {
                $0.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
            }
        }

        func verifies(type: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = outer.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<outer.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            let replacement = "Swift.\(name)(" + inputs.map(\.trimmedDescription).joined(separator: ", ") + ")"
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let function = AbsolutePosition(utf8Offset: start + "Swift.".utf8.count)
            let token = Parser.parse(source: source).token(at: function)
            guard let proposed = token?.parent?.parent?.parent?.as(FunctionCallExprSyntax.self) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                guard matches("s:s3\(name)yxx_xxxdtSLRzlF", at: function, in: file, args: args) else { return false }
                let proposedTypes = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return proposedTypes[proposed] == type &&
                    proposed.arguments.allSatisfy { proposedTypes[$0.expression] == type }
            }
        }

        private func matches(_ usr: String, at position: AbsolutePosition, in path: URL, args: [String]) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position.utf8Offset), arguments: args
            )
            return (try? request.sendIfNotDisabled())?["key.usr"]?.isEqualTo(usr) == true
        }
    }

    final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = Candidate.binaryName(node), node.arguments.contains(where: {
                guard let nested = $0.expression.as(FunctionCallExprSyntax.self) else { return false }
                return Candidate.binaryName(nested)?.text == name.text
            }) {
                calls.append(node)
            }
            return .visitChildren
        }
    }
}
