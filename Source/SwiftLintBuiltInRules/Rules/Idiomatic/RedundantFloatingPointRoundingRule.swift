import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantFloatingPointRoundingRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_floating_point_rounding",
        name: "Redundant Floating-Point Rounding",
        description: "Avoid rounding a floating-point constant that already has an integral value",
        rationale: """
            Rounding a finite integral Float or Double leaves its bit pattern unchanged, including the sign
            of zero. The analyzer follows immutable decimal literals and checks the selected standard method,
            rounding mode and result type. A computed mode can have side effects even for an integral value.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: Double) -> Double { x.rounded() }",
            "let fraction = (1.25).rounded(.up)",
        ]),
        triggeringExamples: #examples([
            "let result = (2.0).↓rounded()",
            "func f() { let x: Float = -0.0; print(x.↓rounded(.down)) }",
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
        return visitor.calls.compactMap { call in
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  let type = types[base], type == "Swift.Float" || type == "Swift.Double", types[call] == type,
                  let mode = Self.mode(of: call, in: path, arguments: compilerArguments),
                  member.declName.baseName.refersToStandardLibrarySymbol(
                      named: call.arguments.isEmpty ? "rounded()" : "rounded(_:)", in: path,
                      compilerArguments: compilerArguments
                  ) else { return nil }
            let value = Self.unwrapped(base)
            var visited = Set<Int>()
            guard let initializer = visitor.constants.value(
                of: value, in: path, arguments: compilerArguments, visited: &visited
            ),
                  let literal = Self.literal(Self.unwrapped(initializer), type: type, types: types,
                                             path: path, arguments: compilerArguments),
                  Self.isUnchanged(literal, type: type, mode: mode),
                  Self.retainsType(
                      of: base, removing: call, type: type, file: file, arguments: compilerArguments
                  ) else { return nil }
            let location = Location(file: file, position: member.declName.baseName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension RedundantFloatingPointRoundingRule {
    static func mode(
        of call: FunctionCallExprSyntax, in path: URL, arguments: [String]
    ) -> FloatingPointRoundingRule? {
        guard !call.arguments.isEmpty else { return .toNearestOrAwayFromZero }
        guard let argument = call.arguments.onlyElement, argument.label == nil,
              let member = argument.expression.as(MemberAccessExprSyntax.self) else { return nil }
        if let base = member.base {
            guard let type = base.as(DeclReferenceExprSyntax.self)?.baseName,
                  type.refersToStandardLibrarySymbol(named: "FloatingPointRoundingRule", in: path,
                                                     compilerArguments: arguments) else { return nil }
        }
        let name = member.declName.baseName
        guard name.refersToStandardLibrarySymbol(named: name.text, in: path, compilerArguments: arguments)
        else { return nil }
        return modes[name.text]
    }

    private static let modes: [String: FloatingPointRoundingRule] = [
        "up": .up,
        "down": .down,
        "towardZero": .towardZero,
        "awayFromZero": .awayFromZero,
        "toNearestOrEven": .toNearestOrEven,
        "toNearestOrAwayFromZero": .toNearestOrAwayFromZero,
    ]

    static func unwrapped(_ expression: ExprSyntax) -> ExprSyntax {
        var current = expression
        while let only = current.as(TupleExprSyntax.self)?.elements.onlyElement,
              only.label == nil, only.trailingComma == nil {
            current = only.expression
        }
        return current
    }

    static func literal(
        _ expression: ExprSyntax, type: String, types: SourceKitExpressionTypes, path: URL, arguments: [String]
    ) -> String? {
        guard types[expression] == type else { return nil }
        let magnitude: ExprSyntax
        let sign: String
        if let prefix = expression.as(PrefixOperatorExprSyntax.self) {
            guard prefix.operator.text == "-", prefix.operator.refersToStandardLibrarySymbol(
                named: String(type.dropFirst("Swift.".count)), in: path, compilerArguments: arguments
            ) else { return nil }
            magnitude = prefix.expression
            sign = "-"
        } else {
            magnitude = expression
            sign = ""
        }
        guard magnitude.is(IntegerLiteralExprSyntax.self) || magnitude.is(FloatLiteralExprSyntax.self) else {
            return nil
        }
        let text = magnitude.trimmedDescription.replacingOccurrences(of: "_", with: "")
        let parts = text.split(separator: ".", maxSplits: 1)
        guard let first = parts.first, first.utf8.allSatisfy({ (48...57).contains($0) }),
              parts.dropFirst().allSatisfy({ $0.allSatisfy { $0 == "0" } }) else { return nil }
        return sign + text
    }

    static func isUnchanged(_ literal: String, type: String, mode: FloatingPointRoundingRule) -> Bool {
        if type == "Swift.Float", let value = Float(literal) {
            return value.isFinite && value.rounded(mode).bitPattern == value.bitPattern
        }
        guard type == "Swift.Double", let value = Double(literal) else { return false }
        return value.isFinite && value.rounded(mode).bitPattern == value.bitPattern
    }

    static func retainsType(
        of base: ExprSyntax,
        removing call: FunctionCallExprSyntax,
        type: String,
        file: SwiftLintFile,
        arguments: [String]
    ) -> Bool {
        let start = base.endPositionBeforeTrailingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        var bytes = Array(file.contents.utf8)
        guard let path = file.path, start <= end, end <= bytes.count else { return false }
        bytes.removeSubrange(start..<end)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        let reference = unwrapped(base).as(DeclReferenceExprSyntax.self)?.baseName
        let identity = reference.flatMap { symbol(of: $0, in: path, arguments: arguments) }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            guard SourceKitExpressionTypes(file: file, compilerArguments: args)[base] == type else { return false }
            guard let reference else { return true }
            return identity != nil && symbol(of: reference, in: file, arguments: args) == identity
        }
    }

    static func symbol(of token: TokenSyntax, in path: URL, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled())?["key.usr"] as? String
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil,
                  node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "rounded"
            else { return }
            calls.append(node)
        }
    }
}
