import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DebugOnlyZipLengthCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "debug_only_zip_length_check",
        name: "Unchecked Zip Length Contract",
        description: "Use a production check for the documented equal-length requirement before zipping these arrays",
        rationale: """
            Swift's zip stops at the shorter input. A debug assertion cannot validate a documented equal-length
            precondition in a normal optimized build. Use precondition or validate the input and report an error.
            This analyzer checks public functions whose two array parameters are compared in a DocC Precondition,
            checked with assert and then zipped. It also checks direct zip, zip-map, Array and Dictionary returns
            that omit the length check. A mapped zip still truncates before the transformation processes unmatched
            elements.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            /// - Precondition: `keys.count == values.count`.
            public func pair(_ keys: [Int], _ values: [String]) -> [(Int, String)] {
                precondition(keys.count == values.count)
                return Array(zip(keys, values))
            }
            """,
            "public func pair(_ a: [Int], _ b: [String]) -> [(Int, String)] { Array(zip(a, b)) }",
        ]),
        triggeringExamples: #examples([
            """
            /// - Precondition: `keys.count == values.count`.
            public func pair(_ keys: [Int], _ values: [String]) -> [(Int, String)] {
                ↓assert(keys.count == values.count)
                return Array(zip(keys, values))
            }
            """,
            """
            /// - Precondition: a.count == b.count.
            public func pair(_ a: [Int], _ b: [Int]) -> [(Int, Int)] {
                Array(↓zip(a, b))
            }
            """,
            """
            /// - Precondition: lhs.count == rhs.count.
            public func sum(_ lhs: [Int], _ rhs: [Int]) -> [Int] {
                return ↓zip(lhs, rhs).map { $0 + $1 }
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
        guard visitor.functions.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.functions.compactMap { function in
            guard function.requiresEqualLengths(types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let position = function.diagnostic.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var functions = [PairingFunction]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let candidate = PairingFunction(node) {
                functions.append(candidate)
            }
        }
    }
}

private struct PairingFunction {
    let name: TokenSyntax
    let parameters: Set<String>
    let check: DebugCountCheck?
    let pair: PairingResult

    var diagnostic: TokenSyntax { check?.assertion ?? pair.zip }

    init?(_ function: FunctionDeclSyntax) {
        let inputs = function.signature.parameterClause.parameters
        let names = Set(inputs.map { ($0.secondName ?? $0.firstName).text })
        guard function.modifiers.contains(keyword: .public),
              function.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, inputs.count == 2, names.count == 2,
              let body = function.body?.statements, let last = body.last?.item,
              let expression = last.as(ReturnStmtSyntax.self)?.expression ?? last.as(ExprSyntax.self),
              let result = expression.as(FunctionCallExprSyntax.self),
              let pair = PairingResult(result, inputs: names) else { return nil }
        if body.count == 2, let first = body.first?.item.as(FunctionCallExprSyntax.self),
           let check = DebugCountCheck(first, inputs: names), pair.map == nil || first.arguments.count == 1 {
            self.check = check
        } else if body.count == 1, function.attributes.isEmpty,
                  inputs.allSatisfy({ $0.attributes.isEmpty && !$0.type.is(AttributedTypeSyntax.self) }) {
            check = nil
        } else {
            return nil
        }
        name = function.name
        parameters = names
        self.pair = pair
    }

    private func hasContract(in xml: String) -> Bool {
        let operands = Set(parameters.map { $0 + ".count" })
        return DocCommentPreconditions.paragraphs(in: xml).contains { text in
            let parts = text.components(separatedBy: "==").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return parts.count == 2 && Set(parts) == operands
        }
    }

    func requiresEqualLengths(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard pair.inputs.allSatisfy({ types[$0]?.hasPrefix("Swift.Array<") == true }),
              pair.zip.refersToStandardLibrarySymbol(named: "zip(_:_:)", in: path, compilerArguments: arguments),
              let xml = name.symbol(in: path, arguments: arguments)?["key.doc.full_as_xml"] as? String,
              hasContract(in: xml),
              check?.isStandard(path: path, arguments: arguments) != false
        else { return false }
        if let map = pair.map {
            return map.refersToStandardLibrarySymbol(named: "map(_:)", in: path, compilerArguments: arguments)
        }
        guard let output = pair.output else { return true }
        let info = output.type.symbol(in: path, arguments: arguments)
        guard info?["key.is_system"]?.isEqualTo(true) == true, info?["key.modulename"]?.isEqualTo("Swift") == true,
              let selected = info?["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
        else { return false }
        return selected.contains {
            $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true &&
                $0["key.modulename"]?.isEqualTo("Swift") == true &&
                $0["key.name"]?.isEqualTo(output.initializer) == true
        }
    }
}

private struct DebugCountCheck {
    let assertion: TokenSyntax
    let equality: TokenSyntax
    let counts: [TokenSyntax]

    init?(_ check: FunctionCallExprSyntax, inputs: Set<String>) {
        guard let assertion = check.calledExpression.lastToken(viewMode: .sourceAccurate), assertion.text == "assert",
              let condition = check.arguments.first?.expression.as(InfixOperatorExprSyntax.self),
              let left = condition.leftOperand.as(MemberAccessExprSyntax.self), left.declName.baseName.text == "count",
              let right = condition.rightOperand.as(MemberAccessExprSyntax.self),
              right.declName.baseName.text == "count",
              let lhs = left.base?.as(DeclReferenceExprSyntax.self)?.baseName.text,
              let rhs = right.base?.as(DeclReferenceExprSyntax.self)?.baseName.text, Set([lhs, rhs]) == inputs,
              let comparison = condition.operator.as(BinaryOperatorExprSyntax.self)?.operator, comparison.text == "=="
        else { return nil }
        self.assertion = assertion
        equality = comparison
        counts = [left.declName.baseName, right.declName.baseName]
    }

    func isStandard(path: URL, arguments: [String]) -> Bool {
        let standardCounts = counts.allSatisfy {
            $0.refersToStandardLibrarySymbol(named: "count", in: path, compilerArguments: arguments)
        }
        return standardCounts &&
            equality.refersToStandardLibrarySymbol(named: "==(_:_:)", in: path, compilerArguments: arguments) &&
            assertion.refersToStandardLibrarySymbol(named: "assert(_:_:file:line:)", in: path,
                                                    compilerArguments: arguments)
    }
}

private struct PairingResult {
    let zip: TokenSyntax
    let inputs: [ExprSyntax]
    let map: TokenSyntax?
    let output: (type: TokenSyntax, initializer: String)?

    init?(_ result: FunctionCallExprSyntax, inputs: Set<String>) {
        guard let name = result.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
        let zipped: FunctionCallExprSyntax
        if let member = result.calledExpression.as(MemberAccessExprSyntax.self), name.text == "map",
           let call = member.base?.as(FunctionCallExprSyntax.self),
           let transform = result.trailingClosure ??
             result.arguments.onlyElement?.expression.as(ClosureExprSyntax.self),
           result.additionalTrailingClosures.isEmpty, result.trailingClosure == nil || result.arguments.isEmpty,
           transform.signature?.capture == nil, transform.signature?.attributes.isEmpty != false {
            map = name
            output = nil
            zipped = call
        } else if name.text == "zip", result.trailingClosure == nil {
            map = nil
            output = nil
            zipped = result
        } else {
            guard result.trailingClosure == nil, let argument = result.arguments.onlyElement,
                  let call = argument.expression.as(FunctionCallExprSyntax.self) else { return nil }
            switch (name.text, argument.label?.text) {
            case ("Array", nil): output = (name, "init(_:)")
            case ("Dictionary", "uniqueKeysWithValues"): output = (name, "init(uniqueKeysWithValues:)")
            default: return nil
            }
            map = nil
            zipped = call
        }
        let names = zipped.arguments.compactMap { $0.expression.as(DeclReferenceExprSyntax.self)?.baseName.text }
        guard let zip = zipped.calledExpression.lastToken(viewMode: .sourceAccurate), zip.text == "zip",
              zipped.arguments.count == 2, zipped.arguments.allSatisfy({ $0.label == nil }), Set(names) == inputs
        else { return nil }
        self.zip = zip
        self.inputs = zipped.arguments.map(\.expression)
    }
}

private extension TokenSyntax {
    func symbol(in path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        ).sendIfNotDisabled()
    }
}
