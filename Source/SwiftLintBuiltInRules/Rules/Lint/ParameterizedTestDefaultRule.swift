import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ParameterizedTestDefaultRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "parameterized_test_default",
        name: "Parameterized Test Default",
        description: "Review a test parameter default when every Swift Testing case supplies that argument",
        rationale: """
            A Swift Testing function with explicit case data receives those values even when a parameter
            declares a default. A literal default can suggest that the test also runs with that value.
            The analyzer checks the Testing macro, the literal cases and parameter types, and verifies that
            the source still compiles without the default. A direct call using the default takes precedence.
            Ordinary helpers, XCTest methods and compiler-rejected test signatures are outside this check.
            """,
        kind: .lint,
        minSwiftVersion: .six,
        nonTriggeringExamples: #examples([
            "import Testing\n@Test(arguments: [1, 2])\nprivate func caseValue(_ value: Int) {}",
            "private func helper(_ value: Int = 0) {}",
        ]),
        triggeringExamples: #examples([
            "import Testing\n@Test(arguments: [1, 2])\nprivate func caseValue(_ value: Int ↓= 0) {}",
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
        guard visitor.functions.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let context = Context(file: file, path: path, arguments: compilerArguments)
        return visitor.functions.flatMap { function -> [StyleViolation] in
            let name = Identifier(function.declaration.name)?.name ?? function.declaration.name.text
            guard !visitor.conditional.contains(name),
                  function.verifiesCalls(visitor.references[name] ?? [], context: context),
                  let macro = function.caseMacro(context: context) else { return [] }
            return function.parameters.compactMap { parameter in
                guard let value = parameter.defaultValue,
                      function.canOmit(value, macro: macro, context: context) else { return nil }
                let location = Location(file: file, position: value.equal.positionAfterSkippingLeadingTrivia)
                let name = parameter.secondName ?? parameter.firstName
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location, reason: "Swift Testing supplies `\(name.text)` in every case")
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var functions = [TestFunction]()
        var references = [String: [DeclReferenceExprSyntax]]()
        var conditional = Set<String>()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let function = TestFunction(node) {
                functions.append(function)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            if let name = Identifier(node.baseName)?.name {
                references[name, default: []].append(node)
            }
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditional.formUnion(node.tokens(viewMode: .sourceAccurate).compactMap { Identifier($0)?.name })
        }
    }
}

private extension ParameterizedTestDefaultRule {
    struct Context {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]

        func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
    }

    struct TestFunction {
        let declaration: FunctionDeclSyntax
        let parameters: FunctionParameterListSyntax
        let attribute: AttributeSyntax
        let cases: [[ExprSyntax]]

        init?(_ node: FunctionDeclSyntax) {
            let parameters = node.signature.parameterClause.parameters
            guard !node.hasError, (1...2).contains(parameters.count),
                  parameters.contains(where: { $0.defaultValue != nil }),
                  node.genericParameterClause == nil, !node.modifiers.contains(where: {
                      ["public", "open", "package", "override"].contains($0.name.text)
                  }), let attribute = node.attributes.compactMap({ $0.as(AttributeSyntax.self) }).first(where: {
                      ["Test", "Testing.Test"].contains($0.attributeName.trimmedDescription)
                  }), let arguments = attribute.arguments?.as(LabeledExprListSyntax.self),
                  let first = arguments.firstIndex(where: { $0.label?.text == "arguments" }),
                  let sources = Self.sources(Array(arguments[first...])),
                  let cases = Self.cases(sources, arity: parameters.count)
            else { return nil }
            declaration = node
            self.parameters = parameters
            self.attribute = attribute
            self.cases = cases
        }

        func verifiesCalls(_ references: [DeclReferenceExprSyntax], context: Context) -> Bool {
            guard let usr = context.symbol(declaration.name)?.symbolIdentifier else { return false }
            return references.allSatisfy { reference in
                guard let used = context.symbol(reference.baseName)?.symbolIdentifier else { return false }
                if usr != used {
                    return true
                }
                let expression = reference.parent?.as(MemberAccessExprSyntax.self).map(ExprSyntax.init) ??
                    ExprSyntax(reference)
                guard let call = expression.parent?.as(FunctionCallExprSyntax.self),
                      call.calledExpression.id == expression.id else { return false }
                return call.arguments.count == parameters.count
            }
        }

        func caseMacro(context: Context) -> String? {
            guard let usr = attribute.atSign.systemMacroUSR(in: context.path, arguments: context.arguments),
                  usr.hasPrefix("s:7Testing4Test") else { return nil }
            let matches = zip(parameters, cases).allSatisfy { parameter, literals in
                guard parameter.modifiers.isEmpty, parameter.ellipsis == nil, parameter.attributes.isEmpty,
                      let name = parameter.type.as(IdentifierTypeSyntax.self)?.name ??
                          parameter.type.as(MemberTypeSyntax.self)?.name,
                      let type = context.symbol(name)?.symbolIdentifier else { return false }
                return literals.allSatisfy { Self.literalType($0) == type } &&
                    parameter.defaultValue.map { Self.literalType($0.value) == type } != false
            }
            return matches ? usr : nil
        }

        func canOmit(_ value: InitializerClauseSyntax, macro: String, context: Context) -> Bool {
            guard value.tokens(viewMode: .sourceAccurate).allSatisfy({
                !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
            }) else { return false }
            let start = value.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = value.endPositionBeforeTrailingTrivia.utf8Offset
            var bytes = Array(context.file.contents.utf8)
            for index in start..<end where bytes[index] != 10 && bytes[index] != 13 {
                bytes[index] = 32
            }
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return context.path.withTypeCheckedBuffer(contents: source, compilerArguments: context.arguments) {
                attribute.atSign.systemMacroUSR(in: $0, arguments: $1) == macro
            }
        }

        private static func sources(_ items: [LabeledExprSyntax]) -> [ArrayExprSyntax]? {
            guard items.dropFirst().allSatisfy({ $0.label == nil }) else { return nil }
            let arrays = items.compactMap { $0.expression.as(ArrayExprSyntax.self) }
            return arrays.count == items.count && arrays.allSatisfy { !$0.elements.isEmpty } ? arrays : nil
        }

        private static func cases(_ sources: [ArrayExprSyntax], arity: Int) -> [[ExprSyntax]]? {
            if sources.count == arity {
                return sources.map { $0.elements.map(\.expression) }
            }
            guard arity == 2, let tuples = sources.onlyElement else { return nil }
            let pairs = tuples.elements.compactMap { item -> [ExprSyntax]? in
                guard let tuple = item.expression.as(TupleExprSyntax.self), tuple.elements.count == 2,
                      tuple.elements.allSatisfy({ $0.label == nil }) else { return nil }
                return tuple.elements.map(\.expression)
            }
            guard pairs.count == tuples.elements.count else { return nil }
            return [pairs.map { $0[0] }, pairs.map { $0[1] }]
        }

        private static func literalType(_ expression: ExprSyntax) -> String? {
            if expression.is(IntegerLiteralExprSyntax.self) {
                return "s:Si"
            }
            if expression.is(BooleanLiteralExprSyntax.self) {
                return "s:Sb"
            }
            if expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil {
                return "s:SS"
            }
            return nil
        }
    }
}
