import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SIMDClampRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "simd_clamp",
        name: "SIMD Clamp",
        description: "Use clamped(lowerBound:upperBound:) for equivalent pointwise SIMD minimum and maximum calls",
        rationale: """
            Swift SIMD vectors provide a lane-wise clamp. The analyzer verifies the two standard library calls
            and the proposed method on the same concrete vector type. Reads must be stable local values,
            with a recognizable lower-bound name to distinguish it from the value being bounded.
            Floating-point operands retain the standard implementation's order to preserve signed zero and
            NaN results. Reversing the nesting can also change integer results when bounds cross in a lane.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f(_ x: SIMD2<Float>, _ lo: SIMD2<Float>, _ hi: SIMD2<Float>) -> SIMD2<Float> {
                pointwiseMin(pointwiseMax(x, lo), hi)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f(_ x: SIMD2<Int>, _ lo: SIMD2<Int>, _ hi: SIMD2<Int>) -> SIMD2<Int> {
                ↓pointwiseMin(pointwiseMax(x, lo), hi)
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let replacement = candidate.replacement(types: types, in: file, path: path, args: compilerArguments),
                  candidate.verifies(replacement, types: types, contents: bytes, path: path, args: compilerArguments)
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.start),
                                  reason: "Use " + replacement + " for this lane-wise clamp")
        }
    }
}

private extension SIMDClampRule {
    struct Candidate {
        let outer: FunctionCallExprSyntax
        let outerName: TokenSyntax
        let innerName: TokenSyntax
        let value: DeclReferenceExprSyntax
        let lower: DeclReferenceExprSyntax
        let upper: DeclReferenceExprSyntax
        let inner: FunctionCallExprSyntax
        let preservesFloatingOrder: Bool

        var start: AbsolutePosition { outer.positionAfterSkippingLeadingTrivia }

        init?(_ call: FunctionCallExprSyntax) {
            guard let minName = Self.function(call, named: "pointwiseMin"), let first = call.arguments.first,
                  let second = call.arguments.last else { return nil }
            let mirrored = first.expression.is(FunctionCallExprSyntax.self)
            guard let inner = (mirrored ? first : second).expression.as(FunctionCallExprSyntax.self),
                  let maxName = Self.function(inner, named: "pointwiseMax"), let left = inner.arguments.first,
                  let right = inner.arguments.last,
                  let upper = (mirrored ? second : first).expression.as(DeclReferenceExprSyntax.self),
                  let firstInput = left.expression.as(DeclReferenceExprSyntax.self),
                  let secondInput = right.expression.as(DeclReferenceExprSyntax.self) else { return nil }
            let lowerFirst = Self.lowerBoundNames.contains(firstInput.baseName.text.lowercased())
            let lowerSecond = Self.lowerBoundNames.contains(secondInput.baseName.text.lowercased())
            guard lowerFirst != lowerSecond else { return nil }
            self.outer = call
            self.outerName = minName
            self.innerName = maxName
            self.inner = inner
            self.preservesFloatingOrder = !mirrored && lowerFirst
            self.upper = upper
            self.lower = lowerFirst ? firstInput : secondInput
            self.value = lowerFirst ? secondInput : firstInput
        }

        func replacement(types: SourceKitExpressionTypes, in file: SwiftLintFile, path: URL, args: [String])
            -> String? {
            guard let type = types[outer], let family = Self.overloadFamily[type], types[inner] == type,
                  preservesFloatingOrder || family == "SL",
                  [value, lower, upper].allSatisfy({
                      types[$0] == type && $0.baseName.refersToImmutableLocalValue(in: file, path: path,
                                                                                   compilerArguments: args)
                  }),
                  [outerName, innerName].allSatisfy({ token in
                      let usr = "s:s12" + token.text + "yxx_xts4SIMDRz" + family + "6ScalarRpzlF"
                      return Self.symbol(at: token.positionAfterSkippingLeadingTrivia, in: path, args: args) == usr
                  }) else { return nil }
            return "\(value.trimmedDescription).clamped(lowerBound: \(lower.trimmedDescription), " +
                "upperBound: \(upper.trimmedDescription))"
        }

        func verifies(
            _ replacement: String,
            types: SourceKitExpressionTypes,
            contents: [UInt8],
            path: URL,
            args: [String]
        ) -> Bool {
            let range = start.utf8Offset..<outer.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count, let type = types[outer], let family = Self.overloadFamily[type]
            else { return false }
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let method = start.advanced(by: value.trimmedDescription.utf8.count + 1)
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, arguments in
                let usr = Self.symbol(at: method, in: file, args: arguments)?.components(separatedBy: "::").first
                return usr == "s:s4SIMDPs" + family + "6ScalarRpzrlE7clamped10lowerBound05upperE0xx_xtF" &&
                    SourceKitExpressionTypes(file: file, compilerArguments: arguments)[
                        range.lowerBound..<(range.lowerBound + replacement.utf8.count)
                    ] == type
            }
        }

        private static func function(_ call: FunctionCallExprSyntax, named name: String) -> TokenSyntax? {
            guard call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
                  let token = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  token.text == name else { return nil }
            return token
        }

        private static func symbol(at position: AbsolutePosition, in path: URL, args: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: args
            )
            return (try? request.sendIfNotDisabled())?["key.usr"] as? String
        }

        private static let lowerBoundNames: Set<String> = [
            "lo",
            "low",
            "lower",
            "lowerbound",
            "lowerlimit",
            "min",
            "minimum",
            "minvalue",
            "minimumvalue",
        ]

        private static let overloadFamily: [String: String] = {
            let integers = ["Int", "UInt"].flatMap { prefix in ["", "8", "16", "32", "64"].map { prefix + $0 } }
            var result = [String: String]()
            for width in [2, 3, 4, 8, 16, 32, 64] {
                for scalar in integers + ["Float16", "Float", "Double"] {
                    result["Swift.SIMD\(width)<Swift.\(scalar)>"] = integers.contains(scalar) ? "SL" : "SF"
                }
            }
            return result
        }()
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
            return .visitChildren
        }
    }
}
