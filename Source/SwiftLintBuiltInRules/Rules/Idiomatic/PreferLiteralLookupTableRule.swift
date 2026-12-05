import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PreferLiteralLookupTableRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_literal_lookup_table",
        name: "Prefer Literal Lookup Table",
        description: "Consider a dictionary for this mapping of literal keys to constant results",
        rationale: """
            A dictionary can express a fixed collection of key-value pairs together. Use a subscript when
            a missing key returns nil, or preserve a fixed fallback with the default-value subscript.
            This rule looks for three or more distinct Int or String keys with ordinary equality,
            literal Int or String results and an explicit fallback. It skips patterns, grouped cases,
            case-specific comments and work performed inside branches.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func name(_ code: Int) -> String {
                switch code { case 1: "one"; case 2: "two"; default: "other" }
            }
            """,
            """
            enum Mode { case off, slow, fast }
            func speed(_ mode: Mode) -> Int {
                switch mode { case .off: 0; case .slow: 10; case .fast: 20 }
            }
            """,
            """
            func value(_ code: Int) -> Int {
                switch code { case 1: 10; case 2: 20; case 3: Int.random(in: 1...30); default: 0 }
            }
            """,
            """
            func amount(_ code: Int, acceptingLegacy: Bool) -> Int {
                switch code { case 1 where acceptingLegacy: 10; case 2: 20; case 3: 30; default: 0 }
            }
            """,
            """
            func value(_ code: Int) -> Int {
                switch code { case 1, 10: 10; case 2: 20; case 3: 30; default: 0 }
            }
            """,
            """
            func ~= (lhs: Int, rhs: Int) -> Bool { lhs % 10 == rhs % 10 }
            func value(_ code: Int) -> Int {
                switch code { case 1: 10; case 2: 20; case 3: 30; default: 0 }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func name(_ code: Int) -> String {
                ↓switch code { case 1: "one"; case 2: "two"; case 3: "three"; default: "other" }
            }
            """,
            """
            func code(_ name: String) -> Int? {
                ↓switch name { case "one": return 1; case "two": return 2; case "three": return 3; default: return nil }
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
        let mappings = Visitor(viewMode: .sourceAccurate).walk(tree: file.syntaxTree, handler: \.mappings)
        guard !mappings.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let index = try? Request.index(file: path.filepath, arguments: compilerArguments).sendIfNotDisabled()
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let matchOffsets = Set(SourceKittenDictionary(index).traverseEntitiesDepthFirst { _, entity -> ByteCount? in
            // The implicit pattern match must be the Swift standard library's generic Equatable ~= function.
            guard entity.kind == "source.lang.swift.ref.function.operator.infix",
                  entity.value["key.is_implicit"]?.isEqualTo(true) == true,
                  entity.value["key.usr"]?.isEqualTo("s:s2teoiySbx_xtSQRzlF") == true,
                  let line = entity.line, let column = entity.column else { return nil }
            return file.stringView.byteOffset(forLine: line, bytePosition: column)
        })
        return mappings.compactMap { mapping in
            guard mapping.matches(types: types, matchOffsets: matchOffsets, path: path, arguments: compilerArguments)
            else { return nil }
            let position = mapping.node.switchKeyword.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var mappings = [Mapping]()

        override func visitPost(_ node: SwitchExprSyntax) {
            if let mapping = Mapping(node) {
                mappings.append(mapping)
            }
        }
    }

    private struct Mapping {
        let node: SwitchExprSyntax
        var keys = [ExprSyntax]()
        var values = [ExprSyntax]()
        let fallback: ExprSyntax
        var implicitReturnType: TokenSyntax?

        init?(_ node: SwitchExprSyntax) {
            guard !node.hasError, node.cases.count >= 4,
                  let last = node.cases.last?.as(SwitchCaseSyntax.self), last.label.is(SwitchDefaultLabelSyntax.self),
                  let result = last.literalResult else { return nil }
            self.node = node
            fallback = result.expression
            if !result.isReturn, !node.hasExplicitValueContext {
                guard let type = node.implicitReturnType else { return nil }
                implicitReturnType = type
            }
            var uniqueKeys = Set<Literal>()
            var uniqueValues = Set<Literal>()
            for element in node.cases.dropLast() {
                guard let clause = element.as(SwitchCaseSyntax.self),
                      let pattern = clause.label.as(SwitchCaseLabelSyntax.self)?.caseItems.onlyElement,
                      pattern.whereClause == nil,
                      let key = pattern.pattern.as(ExpressionPatternSyntax.self)?.expression,
                      let literal = Literal(key), uniqueKeys.insert(literal).inserted, let value = clause.literalResult,
                      value.isReturn == result.isReturn, let constant = Literal(value.expression) else { return nil }
                keys.append(key)
                values.append(value.expression)
                uniqueValues.insert(constant)
            }
            guard uniqueValues.count > 1 else { return nil }
        }

        func matches(
            types: SourceKitExpressionTypes, matchOffsets: Set<ByteCount>, path: URL, arguments: [String]
        ) -> Bool {
            let scalars = ["Swift.Int", "Swift.String"]
            guard let subject = types[node.subject], scalars.contains(subject),
                  keys.allSatisfy({ key in
                      let offset = ByteCount(key.positionAfterSkippingLeadingTrivia.utf8Offset)
                      return types[key] == subject && matchOffsets.contains(offset)
                  }),
                  let first = values.first, let result = types[first], scalars.contains(result),
                  values.allSatisfy({ types[$0] == result }),
                  types[fallback] == (fallback.is(NilLiteralExprSyntax.self) ? "Swift.Optional<\(result)>" : result)
            else { return false }
            guard let implicitReturnType else { return true }
            let name = String(result.dropFirst("Swift.".count))
            return implicitReturnType.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }
}

private enum Literal: Hashable {
    case integer(Int)
    case string(String)

    init?(_ expression: ExprSyntax) {
        if let integer = expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
            self = .integer(integer)
        } else if let string = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            self = .string(string)
        } else {
            return nil
        }
    }
}

private extension SwitchCaseSyntax {
    var literalResult: (expression: ExprSyntax, isReturn: Bool)? {
        guard attribute == nil, let item = statements.onlyElement?.item,
              !tokens(viewMode: .sourceAccurate).contains(where: {
                  $0.leadingTrivia.contains(where: \.isComment) || $0.trailingTrivia.contains(where: \.isComment)
              }) else { return nil }
        let returned = item.as(ReturnStmtSyntax.self)
        guard let expression = returned?.expression ?? item.as(ExprSyntax.self),
              Literal(expression) != nil || expression.is(NilLiteralExprSyntax.self) else { return nil }
        return (expression, returned != nil)
    }
}

private extension SwitchExprSyntax {
    var hasExplicitValueContext: Bool {
        if parent?.is(ReturnStmtSyntax.self) == true {
            return true
        }
        return parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self)?
            .pattern.is(IdentifierPatternSyntax.self) == true
    }

    var implicitReturnType: TokenSyntax? {
        guard let item = parent?.as(ExpressionStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self), list.onlyElement != nil,
              let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self),
              let type = function.signature.returnClause?.type else { return nil }
        let wrapped = type.as(OptionalTypeSyntax.self)?.wrappedType ?? type
        return wrapped.as(IdentifierTypeSyntax.self)?.name ?? wrapped.as(MemberTypeSyntax.self)?.name
    }
}
