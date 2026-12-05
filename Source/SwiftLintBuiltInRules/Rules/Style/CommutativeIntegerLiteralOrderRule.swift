import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct CommutativeIntegerLiteralOrderRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "commutative_integer_literal_order",
        name: "Commutative Integer Literal Order",
        description: "Place the integer literal after the local value in this commutative operation",
        rationale: """
            A project can keep a consistent operand order for addition, multiplication and bitwise operations
            on fixed-width integers. The analyzer verifies the same Swift operator, local binding and result
            type in both orders. Calls, computed properties, strings and floating-point values have different
            evaluation or arithmetic contracts. The yoda_condition rule handles comparisons.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func scale(_ value: Int) -> Int { value * 4 }",
            "func distance(_ value: Int) -> Int { 4 - value }",
            "func caption(_ text: String) -> String { \"Item: \" + text }",
        ]),
        triggeringExamples: #examples([
            "func scale(_ value: Int) -> Int { ↓4 * value }",
            "func combine(_ bits: UInt8) -> UInt8 { ↓0x80 | bits }",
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
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard finder.operations.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.operations.compactMap { operation in
            guard operation.acceptsReordering(locals: finder.locals, types: types, bytes: bytes,
                                              path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: operation.literal.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var locals = Set<Int>()
        var operations = [IntegerCommutation]()

        override func visitPost(_ node: FunctionParameterSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.type.is(IdentifierTypeSyntax.self) || node.type.is(MemberTypeSyntax.self) else { return }
            locals.insert((node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.bindingSpecifier.text == "let", node.attributes.isEmpty else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                    locals.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            }
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let operation = IntegerCommutation(node) {
                operations.append(operation)
            }
        }
    }
}

private struct IntegerCommutation {
    static let integerTypes: Set<String> = [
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

    let expression: InfixOperatorExprSyntax
    let literal: IntegerLiteralExprSyntax
    let operation: TokenSyntax
    let local: DeclReferenceExprSyntax

    init?(_ expression: InfixOperatorExprSyntax) {
        guard let literal = expression.leftOperand.as(IntegerLiteralExprSyntax.self),
              let local = expression.rightOperand.as(DeclReferenceExprSyntax.self),
              let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+", "*", "&+", "&*", "&", "|", "^"].contains(token.text) else { return nil }
        self.expression = expression
        self.literal = literal
        operation = token
        self.local = local
    }

    func acceptsReordering(
        locals: Set<Int>,
        types: SourceKitExpressionTypes,
        bytes: [UInt8],
        path: URL,
        arguments: [String]
    ) -> Bool {
        guard let type = types[expression], Self.integerTypes.contains(type), types[literal] == type,
              types[local] == type else { return false }
        let left = literal.integerOperandRange
        let right = local.integerOperandRange
        let operatorPosition = operation.positionAfterSkippingLeadingTrivia.utf8Offset
        guard let standard = path.integerOrderSymbol(at: operatorPosition, arguments: arguments),
              standard["key.is_system"]?.isEqualTo(true) == true,
              standard["key.modulename"]?.isEqualTo("Swift") == true,
              let selected = standard["key.usr"] as? String,
              let reference = path.integerOrderSymbol(at: right.lowerBound, arguments: arguments),
              reference["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              path.matchesSourceKitFilePath(reference["key.filepath"] as? String),
              let definition = reference["key.offset"] as? Int64,
              locals.contains(Int(definition)), let variable = reference["key.usr"] as? String else { return false }
        let range = left.lowerBound..<right.upperBound
        var edited = bytes
        edited.replaceSubrange(range, with: bytes[right] + bytes[left.upperBound..<right.lowerBound] + bytes[left])
        guard let source = String(bytes: edited, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let movedOperator = operatorPosition + right.count - left.count
            let newOperator = virtual.integerOrderSymbol(at: movedOperator, arguments: inputs)
            let newVariable = virtual.integerOrderSymbol(at: left.lowerBound, arguments: inputs)
            return newOperator?["key.usr"]?.isEqualTo(selected) == true &&
                newVariable?["key.usr"]?.isEqualTo(variable) == true &&
                SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)[range] == type
        }
    }
}

private extension ExprSyntaxProtocol {
    var integerOperandRange: Range<Int> {
        positionAfterSkippingLeadingTrivia.utf8Offset..<endPositionBeforeTrailingTrivia.utf8Offset
    }
}

private extension URL {
    func integerOrderSymbol(at offset: Int, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}
