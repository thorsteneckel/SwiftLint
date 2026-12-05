import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Validates an identity conversion and resolves the original call context again with its operand alone.
enum StandardScalarConversion {
    static func positions(
        in file: SwiftLintFile,
        arguments: [String],
        matching predicate: (ExprSyntax) -> Bool
    ) -> [AbsolutePosition] {
        guard let path = file.path else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let candidates = visitor.candidates.filter { predicate($0.value) }
        guard candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: arguments)
        let contents = Array(file.contents.utf8)
        return candidates.compactMap { candidate in
            guard let type = types[candidate.value], supported.contains(type),
                  candidate.isIdentity(type: type, result: types[candidate.call], path: path, arguments: arguments),
                  candidate.preserves(type: type, types: types, contents: contents, path: path, arguments: arguments)
            else { return nil }
            return candidate.call.positionAfterSkippingLeadingTrivia
        }
    }

    static func isLiteral(_ value: ExprSyntax) -> Bool {
        value.is(IntegerLiteralExprSyntax.self) || value.is(FloatLiteralExprSyntax.self) ||
            value.is(BooleanLiteralExprSyntax.self) ||
            value.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
    }

    private static let supported = Set([
        "String",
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

    private static func symbol(_ token: TokenSyntax, in path: URL, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }

    private typealias Nominal = (name: TokenSyntax, receiver: TokenSyntax, qualifier: TokenSyntax?)

    private struct Candidate {
        let call: FunctionCallExprSyntax
        let name: TokenSyntax
        let receiver: TokenSyntax
        let qualifier: TokenSyntax?
        let value: ExprSyntax
        let enclosing: [(call: FunctionCallExprSyntax, name: TokenSyntax)]

        private static let identities: Set<String> = [
            "s:SZss17FixedWidthIntegerRzrlEyxqd__cSzRd__lufc",
            "s:SUss17FixedWidthIntegerRzrlEyxqd__cSzRd__lufc",
            "s:SdyS2dcfc",
            "s:SfyS2fcfc",
            "s:SbyS2bcfc",
            "s:SSySSxcs25LosslessStringConvertibleRzSTRzSJ7ElementSTRtzlufc",
        ]

        func isIdentity(type: String, result: String?, path: URL, arguments: [String]) -> Bool {
            if let qualifier,
               symbol(qualifier, in: path, arguments: arguments)?.kind != "source.lang.swift.ref.module" {
                return false
            }
            guard let typeRef = symbol(receiver, in: path, arguments: arguments),
                  typeRef.kind == "source.lang.swift.ref.struct" || typeRef.kind == "source.lang.swift.ref.typealias",
                  let info = name.id == receiver.id ? typeRef : symbol(name, in: path, arguments: arguments)
            else { return false }
            if isLiteral(value), result == nil, info.secondarySymbols.isEmpty,
               info.kind == "source.lang.swift.ref.struct", info.moduleName == "Swift", let name = info.name {
                // The compiler folds Int(1) and other direct literal type coercions without an initializer call.
                return type == "Swift." + name
            }
            guard result == type else { return false }
            let resolved = [info] + info.secondarySymbols
            return resolved.contains { reference in
                guard reference.moduleName == "Swift", reference.name == "init(_:)",
                      let usr = reference.symbolIdentifier,
                      let base = usr.components(separatedBy: "::SYNTHESIZED::").first else { return false }
                return Self.identities.contains(base)
            }
        }

        func preserves(
            type: String,
            types: SourceKitExpressionTypes,
            contents: [UInt8],
            path: URL,
            arguments: [String]
        ) -> Bool {
            let nested = value.as(FunctionCallExprSyntax.self)
            let operand = nested.flatMap { NestedOperand($0, types: types, path: path, arguments: arguments) }
            guard nested == nil || operand != nil else { return false }
            let originalSymbols = enclosing.compactMap { identity($0.name, path: path, arguments: arguments) }
            let originalResults = enclosing.compactMap { types[$0.call] }
            let variable = value.as(DeclReferenceExprSyntax.self)?.baseName
            let variableID = variable.flatMap { identity($0, path: path, arguments: arguments) }
            if variable != nil, variableID == nil {
                return false
            }
            guard originalSymbols.count == enclosing.count, originalResults.count == enclosing.count
            else { return false }
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = call.endPositionBeforeTrailingTrivia.utf8Offset
            let prefix = start..<value.positionAfterSkippingLeadingTrivia.utf8Offset
            let suffix = value.endPositionBeforeTrailingTrivia.utf8Offset..<end
            guard suffix.upperBound <= contents.count else { return false }
            var bytes = contents
            for range in [prefix, suffix] {
                for index in range where bytes[index] != 10 && bytes[index] != 13 {
                    bytes[index] = 32
                }
            }
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let proposed = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard proposed[value] == type,
                      operand?.matches(types: proposed, path: file, arguments: args) != false else { return false }
                if let variable, identity(variable, path: file, arguments: args) != variableID {
                    return false
                }
                return enclosing.enumerated().allSatisfy { index, context in
                    proposed[context.call] == originalResults[index] &&
                        identity(context.name, path: file, arguments: args) == originalSymbols[index]
                }
            }
        }

        private func identity(_ token: TokenSyntax, path: URL, arguments: [String]) -> [String]? {
            guard let primary = symbol(token, in: path, arguments: arguments) else { return nil }
            let items = [primary] + primary.secondarySymbols
            let identities = items.compactMap(\.symbolIdentifier)
            return identities.count == items.count ? identities.sorted() : nil
        }
    }

    private struct NestedOperand {
        let input: DeclReferenceExprSyntax
        let callee: TokenSyntax
        let type: String
        let parameter: String
        let initializer: String

        init?(_ call: FunctionCallExprSyntax, types: SourceKitExpressionTypes, path: URL, arguments: [String]) {
            guard call.trailingClosure == nil, let argument = call.arguments.onlyElement, argument.label == nil,
                  let input = argument.expression.as(DeclReferenceExprSyntax.self),
                  let nominal = Visitor.nominal(call.calledExpression), let type = types[input],
                  let parameter = symbol(input.baseName, in: path, arguments: arguments)?.symbolIdentifier,
                  let reference = symbol(nominal.name, in: path, arguments: arguments),
                  let initializer = Self.standardInitializer(reference) else { return nil }
            self.input = input
            callee = nominal.name
            self.type = type
            self.parameter = parameter
            self.initializer = initializer
        }

        func matches(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            guard types[input] == type,
                  symbol(input.baseName, in: path, arguments: arguments)?.symbolIdentifier == parameter,
                  let reference = symbol(callee, in: path, arguments: arguments) else { return false }
            return Self.standardInitializer(reference) == initializer
        }

        private static func standardInitializer(_ reference: SourceKittenDictionary) -> String? {
            let selected = ([reference] + reference.secondarySymbols).filter {
                $0.moduleName == "Swift" && $0.name == "init(_:)"
            }
            return selected.onlyElement?.symbolIdentifier
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
                  argument.label == nil, let nominal = Self.nominal(node.calledExpression),
                  let contexts = Self.contexts(of: node),
                  node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(call: node, name: nominal.name, receiver: nominal.receiver,
                                        qualifier: nominal.qualifier, value: argument.expression, enclosing: contexts))
        }

        static func nominal(_ expression: ExprSyntax) -> Nominal? {
            let explicit = expression.as(MemberAccessExprSyntax.self).flatMap {
                $0.declName.baseName.tokenKind == .keyword(.`init`) ? $0 : nil
            }
            let nominal = explicit?.base ?? expression
            if let token = nominal.as(DeclReferenceExprSyntax.self)?.baseName {
                return (explicit?.declName.baseName ?? token, token, nil)
            }
            guard let member = nominal.as(MemberAccessExprSyntax.self),
                  let root = member.base?.as(DeclReferenceExprSyntax.self)?.baseName, root.text == "Swift"
            else { return nil }
            return (explicit?.declName.baseName ?? member.declName.baseName, member.declName.baseName, root)
        }

        private static func contexts(of call: FunctionCallExprSyntax) -> [(FunctionCallExprSyntax, TokenSyntax)]? {
            var parents = [(FunctionCallExprSyntax, TokenSyntax)]()
            var current = call
            while let argument = current.parent?.as(LabeledExprSyntax.self),
                  let parent = argument.parent?.parent?.as(FunctionCallExprSyntax.self) {
                guard parent.arguments.count == 1, parent.trailingClosure == nil,
                      let name = parent.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                          parent.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
                parents.append((parent, name))
                current = parent
            }
            if let binding = current.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               binding.pattern.is(IdentifierPatternSyntax.self),
               let decl = binding.parent?.parent?.as(VariableDeclSyntax.self), decl.attributes.isEmpty {
                return parents
            }
            if current.parent?.is(ReturnStmtSyntax.self) == true ||
                current.parent?.is(CodeBlockItemSyntax.self) == true {
                return parents
            }
            return nil
        }
    }
}
