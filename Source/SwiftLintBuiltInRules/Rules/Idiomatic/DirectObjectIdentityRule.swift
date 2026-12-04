import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DirectObjectIdentityRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "direct_object_identity",
        name: "Direct Object Identity",
        description: "Compare two object references directly with `===` or `!==`",
        rationale: """
            Comparing two freshly constructed `ObjectIdentifier` values can obscure an object identity check.
            The analyzer recognizes the Swift standard library initializer for class instances, including actors,
            and the standard equality or inequality operator. It checks direct references to parameters and
            immutable bindings so both objects are already available. It verifies the proposed identity operator
            in a private SourceKit editor to account for overloads from the project.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func same(_ a: AnyObject, _ b: AnyObject) -> Bool { a === b }",
            "func same(_ a: Any.Type, _ b: Any.Type) -> Bool { ObjectIdentifier(a) == ObjectIdentifier(b) }",
            "func same(_ a: ObjectIdentifier, _ b: ObjectIdentifier) -> Bool { a == b }",
        ]),
        triggeringExamples: #examples([
            "func same(_ a: AnyObject, _ b: AnyObject) -> Bool { ObjectIdentifier(a) ↓== ObjectIdentifier(b) }",
            "func differ(_ a: AnyObject, _ b: AnyObject) -> Bool { Swift.ObjectIdentifier(a) ↓!= ObjectIdentifier(b) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.comparisons.isNotEmpty else { return [] }
        let contents = Array(file.contents.utf8)
        func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia.utf8Offset),
                arguments: compilerArguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
        return visitor.comparisons.compactMap { comparison in
            guard let operation = symbol(comparison.operatorToken), operation.isSwiftStandardLibrary,
                  operation.name == "\(comparison.operatorToken.text)(_:_:)",
                  [comparison.left, comparison.right].allSatisfy({ operand in
                      guard let initializer = symbol(operand.constructor), initializer.isInstanceIdentifierConstructor,
                            let reference = symbol(operand.reference),
                            path.matchesSourceKitFilePath(reference.value["key.filepath"] as? String),
                            let offset = reference.offset else { return false }
                      return visitor.stableDeclarations.contains(offset.value)
                  }), comparison.hasStandardIdentityOperator(
                      in: contents, path: path, compilerArguments: compilerArguments
                  ) else { return nil }
            let position = comparison.operatorToken.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension DirectObjectIdentityRule {
    final class Visitor: SyntaxVisitor {
        var stableDeclarations = Set<Int>()
        var comparisons = [Comparison]()

        override func visitPost(_ node: FunctionParameterSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty else { return }
            stableDeclarations.insert((node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.bindingSpecifier.tokenKind == .keyword(.let), node.attributes.isEmpty,
                  node.modifiers.isEmpty else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                if let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                    stableDeclarations.insert(identifier.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            }
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  token.text == "==" || token.text == "!=", let left = Operand(node.leftOperand),
                  let right = Operand(node.rightOperand) else { return }
            comparisons.append(Comparison(left: left, operatorToken: token, right: right))
        }
    }

    struct Comparison {
        let left: Operand
        let operatorToken: TokenSyntax
        let right: Operand

        func hasStandardIdentityOperator(in contents: [UInt8], path: URL, compilerArguments: [String]) -> Bool {
            let range = left.sourceRange.lowerBound..<right.sourceRange.upperBound
            guard range.upperBound <= contents.count else { return false }
            let identity = operatorToken.text == "==" ? "===" : "!=="
            let prefix = "(\(left.reference.text) "
            let replacement = "\(prefix)\(identity) \(right.reference.text))"
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(
                source, replacing: path, compilerArguments: compilerArguments
            ) { file, args in
                let offset = ByteCount(range.lowerBound + prefix.utf8.count)
                let request = Request.cursorInfoWithoutSymbolGraph(file: file.filepath, offset: offset, arguments: args)
                guard let response = try? request.sendIfNotDisabled() else { return false }
                let symbol = SourceKittenDictionary(response)
                return symbol.isSwiftStandardLibrary && symbol.name == "\(identity)(_:_:)"
            }
        }
    }

    struct Operand {
        let constructor: TokenSyntax
        let reference: TokenSyntax
        let sourceRange: Range<Int>

        init?(_ expression: ExprSyntax) {
            guard let call = expression.as(FunctionCallExprSyntax.self), !call.hasError,
                  call.trailingClosure == nil, let argument = call.arguments.onlyElement, argument.label == nil,
                  let reference = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
            let token = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
            guard let token, token.text == "ObjectIdentifier" else { return nil }
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            sourceRange = start..<call.endPositionBeforeTrailingTrivia.utf8Offset
            constructor = token
            self.reference = reference
        }
    }
}

private extension SourceKittenDictionary {
    var isSwiftStandardLibrary: Bool {
        moduleName == "Swift" && value["key.is_system"]?.isEqualTo(true) == true
    }

    /// The selected secondary symbol is `Swift.ObjectIdentifier.init(_: AnyObject)`.
    var isInstanceIdentifierConstructor: Bool {
        isSwiftStandardLibrary && secondarySymbols.contains {
            $0.isSwiftStandardLibrary && $0.value["key.usr"]?.isEqualTo("s:SOySOyXlcfc") == true
        }
    }
}
