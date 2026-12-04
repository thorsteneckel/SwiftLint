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
            immutable bindings so both objects are already available at the comparison.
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
                            reference.value["key.filepath"]?.isEqualTo(path.filepath) == true,
                            let offset = reference.offset else { return false }
                      return visitor.stableDeclarations.contains(offset.value)
                  }) else { return nil }
            let position = comparison.operatorToken.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension DirectObjectIdentityRule {
    final class Visitor: SyntaxVisitor {
        var stableDeclarations = Set<Int>()
        var comparisons = [(left: Operand, operatorToken: TokenSyntax, right: Operand)]()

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
            comparisons.append((left, token, right))
        }
    }

    struct Operand {
        let constructor: TokenSyntax
        let reference: TokenSyntax

        init?(_ expression: ExprSyntax) {
            guard let call = expression.as(FunctionCallExprSyntax.self), !call.hasError,
                  call.trailingClosure == nil, let argument = call.arguments.onlyElement, argument.label == nil,
                  let reference = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
            let token = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
            guard let token, token.text == "ObjectIdentifier" else { return nil }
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
