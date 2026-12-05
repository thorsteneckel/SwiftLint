import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct NamedSyntaxChildRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "named_syntax_child",
        name: "Named Syntax Child",
        description: "Use a concrete SwiftSyntax node's named property to read a known direct child",
        rationale: """
            A concrete node exposes typed properties for its arguments, signature, body and other
            children. Searching all its direct children for a unique layout component obscures which
            part of the node the rule reads. Use the named property and wrap it in `Syntax` when the
            caller needs the type-erased node.

            The analyzer checks selected concrete layouts and `children(viewMode: .all).first(where:)`.
            Other view modes can omit missing children. Generic visitors and searches that may match
            several children can continue to iterate.
            """,
        kind: .idiomatic,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.searches.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.searches.compactMap { search -> StyleViolation? in
            guard let property = search.property(in: file, path: path, arguments: compilerArguments) else { return nil }
            let reason = "Read `\(search.receiver.text).\(property)` to access this direct SwiftSyntax child"
            let location = Location(file: file, position: search.first.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct Search {
        // These child types occur in only one slot. Erased expressions and tokens can appear in several slots.
        static let properties = [
            "FunctionCallExprSyntax": [
                "LabeledExprListSyntax": "arguments",
                "MultipleTrailingClosureElementListSyntax": "additionalTrailingClosures",
            ],
            "FunctionDeclSyntax": ["FunctionSignatureSyntax": "signature", "CodeBlockSyntax": "body"],
            "VariableDeclSyntax": ["PatternBindingListSyntax": "bindings"],
            "MemberBlockSyntax": ["MemberBlockItemListSyntax": "members"],
            "FunctionParameterClauseSyntax": ["FunctionParameterListSyntax": "parameters"],
            "CodeBlockSyntax": ["CodeBlockItemListSyntax": "statements"],
            "SourceFileSyntax": ["CodeBlockItemListSyntax": "statements"],
        ]

        let call: FunctionCallExprSyntax
        let first: TokenSyntax
        let receiver: TokenSyntax
        let children: TokenSyntax
        let mode: TokenSyntax
        let predicate: TokenSyntax
        let type: TokenSyntax

        init?(_ call: FunctionCallExprSyntax) {
            guard let first = call.calledExpression.as(MemberAccessExprSyntax.self),
                  first.declName.baseName.text == "first", let children = first.base?.as(FunctionCallExprSyntax.self),
                  let method = children.calledExpression.as(MemberAccessExprSyntax.self),
                  method.declName.baseName.text == "children", let base = method.base?.as(DeclReferenceExprSyntax.self),
                  let argument = children.arguments.onlyElement, argument.label?.text == "viewMode",
                  let mode = argument.expression.as(MemberAccessExprSyntax.self)?.declName.baseName, mode.text == "all",
                  let closure = Self.closure(in: call), closure.signature == nil,
                  let item = closure.statements.onlyElement?.item, let test = item.as(FunctionCallExprSyntax.self),
                  let member = test.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "is",
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "$0",
                  let parameter = test.arguments.onlyElement, parameter.label == nil,
                  let metatype = parameter.expression.as(MemberAccessExprSyntax.self),
                  metatype.declName.baseName.text == "self", let type = metatype.base?.as(DeclReferenceExprSyntax.self)
            else { return nil }
            self.call = call
            self.first = first.declName.baseName
            receiver = base.baseName
            self.children = method.declName.baseName
            self.mode = mode
            predicate = member.declName.baseName
            self.type = type.baseName
        }

        private static func closure(in call: FunctionCallExprSyntax) -> ClosureExprSyntax? {
            guard call.additionalTrailingClosures.isEmpty else { return nil }
            if call.arguments.isEmpty {
                return call.trailingClosure
            }
            guard call.trailingClosure == nil, let argument = call.arguments.onlyElement,
                  argument.label?.text == "where"
            else { return nil }
            return argument.expression.as(ClosureExprSyntax.self)
        }

        func property(in file: SwiftLintFile, path: URL, arguments: [String]) -> String? {
            func symbol(_ token: TokenSyntax) -> [String]? {
                ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
            }
            guard let components = symbol(children), components.count == 3, components[0] == "SwiftSyntax",
                  components[2] == "children(viewMode:)", let property = Self.properties[components[1]]?[type.text],
                  symbol(first) == ["Swift", "Sequence", "first(where:)"],
                  symbol(mode) == ["SwiftSyntax", "SyntaxTreeViewMode", "all"],
                  symbol(predicate) == ["SwiftSyntax", "Syntax", "is(_:)"],
                  let target = ResolvedSymbolPath(at: type, in: path, compilerArguments: arguments),
                  target.components == ["SwiftSyntax", type.text] else { return nil }
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = call.endPositionBeforeTrailingTrivia.utf8Offset
            let prefix = "(SwiftSyntax.Syntax(\(receiver.text)."
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: (prefix + property + ") as SwiftSyntax.Syntax?)").utf8)
            let position = AbsolutePosition(utf8Offset: start + prefix.utf8.count)
            guard let source = String(bytes: bytes, encoding: .utf8),
                  let name = Parser.parse(source: source).token(at: position)
            else { return nil }
            let valid = path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let field = ResolvedSymbolPath(at: name, in: virtual, compilerArguments: inputs)
                return field?.components == ["SwiftSyntax", components[1], property] &&
                    field?.typeIdentifier(named: type.text) == target.preciseIdentifier
            }
            return valid ? property : nil
        }
    }

    private final class Visitor: SyntaxVisitor {
        var searches = [Search]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let search = Search(node) {
                searches.append(search)
            }
        }
    }
}
