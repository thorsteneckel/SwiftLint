import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SingleElementContainsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_element_contains",
        name: "Single Element Contains",
        description: "Compare two standard values directly instead of searching a one-element array",
        rationale: """
            A standard array containing one standard scalar only compares that element with the search
            argument. Write the element on the left of `==` to retain evaluation order. The analyzer
            checks the types and referenced variables, properties and functions before and after the
            change. Optional promotions and user-defined equality or search methods have other contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: Int?, _ b: Int?) -> Bool { [a].contains(b) }",
            "func f(_ a: Int, _ b: Int) -> Bool { [a, b].contains(b) }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: Int, _ b: Int) -> Bool { ↓[a].contains(b) }",
            #"func f(_ name: String) -> Bool { ↓["me"].contains(name) }"#,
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
            guard let type = types[candidate.left.expression], Self.scalars.contains(type),
                  types[candidate.right.expression] == type, types[candidate.array] == "Swift.Array<\(type)>",
                  types[candidate.call] == "Swift.Bool", candidate.contains.refersToStandardLibrarySymbol(
                      named: "contains(_:)", in: path, compilerArguments: compilerArguments
                  ), candidate.verifies(type: type, contents: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let scalars = Set([
        "String",
        "Substring",
        "Character",
        "Bool",
        "Float",
        "Double",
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

private extension SingleElementContainsRule {
    struct Operand {
        let expression: ExprSyntax
        private let names: [TokenSyntax]

        init?(_ expression: ExprSyntax) {
            self.expression = expression
            if expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
                expression.is(BooleanLiteralExprSyntax.self) ||
                expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil {
                names = []
                return
            }
            let reference: ExprSyntax
            if let call = expression.as(FunctionCallExprSyntax.self) {
                guard call.arguments.isEmpty, call.trailingClosure == nil else { return nil }
                reference = call.calledExpression
            } else {
                reference = expression
            }
            if let name = reference.as(DeclReferenceExprSyntax.self)?.baseName {
                names = [name]
            } else if let member = reference.as(MemberAccessExprSyntax.self) {
                guard let base = member.base else {
                    names = [member.declName.baseName]
                    return
                }
                guard let root = base.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
                names = [root, member.declName.baseName]
            } else {
                return nil
            }
        }

        func symbols(in path: URL, arguments: [String]) -> [[String]]? {
            let symbols = names.compactMap { token -> [String]? in
                let offset = ByteCount(token.positionAfterSkippingLeadingTrivia)
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: offset, arguments: arguments
                )
                guard let response = try? request.sendIfNotDisabled() else { return nil }
                let info = SourceKittenDictionary(response)
                if info.kind == "source.lang.swift.ref.module", let name = info.moduleName {
                    return [name]
                }
                let resolved = [info] + info.secondarySymbols
                let identities = resolved.compactMap(\.symbolIdentifier)
                return identities.count == resolved.count ? identities.sorted() : nil
            }
            return symbols.count == names.count ? symbols : nil
        }
    }

    struct Candidate {
        let call: FunctionCallExprSyntax
        let contains: TokenSyntax
        let array: ArrayExprSyntax
        let left: Operand
        let right: Operand

        func verifies(type: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            guard let lhs = left.symbols(in: path, arguments: arguments),
                  let rhs = right.symbols(in: path, arguments: arguments) else { return false }
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<call.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            let prefix = "(" + left.expression.trimmedDescription + " "
            let replacement = prefix + "== " + right.expression.trimmedDescription + ")"
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let token = Parser.parse(source: source).token(at: AbsolutePosition(utf8Offset: start + prefix.utf8.count))
            guard let operation = token?.parent?.parent?.parent?.as(SequenceExprSyntax.self),
                  let first = operation.elements.first, let last = operation.elements.last,
                  let newLeft = Operand(first), let newRight = Operand(last) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard token?.refersToStandardLibrarySymbol(
                    named: "==(_:_:)", in: file, compilerArguments: args
                ) == true,
                      types[first] == type, types[last] == type, types[operation] == "Swift.Bool" else { return false }
                return newLeft.symbols(in: file, arguments: args) == lhs &&
                    newRight.symbols(in: file, arguments: args) == rhs
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
                  argument.label == nil, let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "contains", let array = member.base?.as(ArrayExprSyntax.self),
                  let element = array.elements.onlyElement, let left = Operand(element.expression),
                  let right = Operand(argument.expression), node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(call: node, contains: member.declName.baseName, array: array,
                                        left: left, right: right))
        }
    }
}
