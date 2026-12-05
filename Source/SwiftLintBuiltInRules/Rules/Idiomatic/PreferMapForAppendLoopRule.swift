import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PreferMapForAppendLoopRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_map_for_append_loop",
        name: "Prefer Map for Append Loop",
        description: "Use map to return this one-to-one transformation of the input",
        rationale: """
            A map expresses an ordered transformation that produces one result per input. The analyzer looks for
            a fresh standard array, a single append in a loop and an immediate return. It verifies the original
            operations and checks that the proposed closure resolves to the same standard library declarations.
            Keep loops that reserve capacity, filter elements, perform additional work or build on an existing array.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f(_ items: [Int]) -> [Int] {
                var out: [Int] = []
                for item in items where item > 0 { out.append(item * 2) }
                return out
            }
            """,
            """
            func f(_ items: [Int]) -> [Int] {
                var out = [Int]()
                out.reserveCapacity(items.count + 1)
                for item in items { out.append(item * 2) }
                out.append(0)
                return out
            }
            """,
            """
            func f(_ items: [Int], _ record: (Int) -> Int) -> [Int] {
                var out = [Int]()
                for item in items { out.append(record(item)) }
                return out
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f(_ items: [Int]) -> [Int] {
                var out: [Int] = []
                ↓for item in items { out.append(item * 2) }
                return out
            }
            """,
            """
            func lengths(_ names: [String]) -> [Int] {
                var result = [Int]()
                ↓for name in names { result.append(name.count) }
                return result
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
        let loops = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.loops)
        guard loops.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let index = try? Request.index(file: path.filepath, arguments: compilerArguments).sendIfNotDisabled()
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let initializers = Set(SourceKittenDictionary(index).traverseEntitiesDepthFirst { _, entity -> ByteCount? in
            // Array.init() and Array.init(arrayLiteral:) selected by the compiler, including sugar such as [Int]().
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  let usr = entity.value["key.usr"] as? String,
                  ["s:S2ayxGycfc", "s:Sa12arrayLiteralSayxGxd_tcfc"].contains(usr),
                  let line = entity.line, let column = entity.column else { return nil }
            return file.stringView.byteOffset(forLine: line, bytePosition: column)
        })
        return loops.compactMap { loop in
            let offset = ByteCount(loop.seed.positionAfterSkippingLeadingTrivia.utf8Offset)
            guard initializers.contains(offset),
                  loop.resolvesMap(types: types, source: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let position = loop.loop.forKeyword.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var loops = [AppendLoop]()

        override func visitPost(_ loop: ForStmtSyntax) {
            if let candidate = AppendLoop(loop) {
                loops.append(candidate)
            }
        }
    }
}

private struct AppendLoop {
    let loop: ForStmtSyntax
    let seed: ExprSyntax
    let append: TokenSyntax
    let transform: ExprSyntax
    let projection: Projection
    let start: AbsolutePosition
    let end: AbsolutePosition

    init?(_ loop: ForStmtSyntax) {
        guard !loop.hasError, loop.tryKeyword == nil, loop.awaitKeyword == nil, loop.caseKeyword == nil,
              loop.whereClause == nil, loop.typeAnnotation == nil, loop.sequence.is(DeclReferenceExprSyntax.self),
              let element = loop.pattern.as(IdentifierPatternSyntax.self),
              let item = loop.parent?.as(CodeBlockItemSyntax.self),
              let siblings = item.parent?.as(CodeBlockItemListSyntax.self),
              let index = siblings.index(of: item), index != siblings.startIndex else { return nil }
        let before = siblings.index(before: index)
        let after = siblings.index(after: index)
        guard after == siblings.index(before: siblings.endIndex),
              let returned = siblings[after].item.as(ReturnStmtSyntax.self),
              let declaration = siblings[before].item.as(VariableDeclSyntax.self),
              declaration.attributes.isEmpty, declaration.modifiers.isEmpty,
              declaration.bindingSpecifier.tokenKind == .keyword(.var), let binding = declaration.bindings.onlyElement,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
              !siblings[..<before].contains(where: { $0.canRefer(to: pattern.identifier) }),
              binding.accessorBlock == nil, let seed = binding.initializer?.value, seed.isEmptyArrayConstruction,
              let call = loop.body.statements.onlyElement?.item.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "append", member.base?.refers(to: pattern) == true,
              let argument = call.arguments.onlyElement, argument.label == nil,
              returned.expression?.refers(to: pattern) == true,
              let projection = Projection(argument.expression, element: element) else { return nil }
        self.loop = loop
        self.seed = seed
        append = member.declName.baseName
        transform = argument.expression
        self.projection = projection
        start = declaration.positionAfterSkippingLeadingTrivia
        end = returned.endPositionBeforeTrailingTrivia
    }

    func resolvesMap(types: SourceKitExpressionTypes, source: String, path: URL, arguments: [String]) -> Bool {
        guard let result = types[transform], types[seed] == "Swift.Array<\(result)>",
              let sequence = types[loop.sequence],
              sequence.hasPrefix("Swift.Array<") || sequence.hasPrefix("Swift.ArraySlice<") ||
                  ["Swift.Range<Swift.Int>", "Swift.ClosedRange<Swift.Int>"].contains(sequence),
              projection.operands.allSatisfy({ Projection.scalars.contains(types[$0] ?? "") }),
              path.standardSymbol(named: "append(_:)", offset: append.positionAfterSkippingLeadingTrivia.utf8Offset,
                                  arguments: arguments) != nil else { return false }
        let original = projection.symbols.compactMap { token, name in
            path.standardSymbol(named: name, offset: token.positionAfterSkippingLeadingTrivia.utf8Offset,
                                arguments: arguments)
        }
        guard original.count == projection.symbols.count else { return false }
        let bytes = source.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start.utf8Offset, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: end.utf8Offset, limitedBy: bytes.endIndex)
        else { return false }
        let prefix = "return " + loop.sequence.trimmedDescription + "."
        let closure = "map { " + loop.pattern.trimmedDescription + " in "
        var contents = source
        contents.replaceSubrange(lower..<upper, with: prefix + closure + transform.trimmedDescription + " }")
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let method = start.utf8Offset + prefix.utf8.count
            let expression = method + closure.utf8.count
            let range = expression..<(expression + transform.trimmedLength.utf8Length)
            guard virtual.standardSymbol(named: "map(_:)", offset: method, arguments: inputs) != nil,
                  SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)[range] == result
            else { return false }
            let start = transform.positionAfterSkippingLeadingTrivia.utf8Offset
            return zip(projection.symbols, original).allSatisfy { symbol, usr in
                let relative = symbol.0.positionAfterSkippingLeadingTrivia.utf8Offset - start
                return virtual.standardSymbol(named: symbol.1, offset: expression + relative, arguments: inputs) == usr
            }
        }
    }
}

private struct Projection {
    static let scalars: Set<String> = [
        "Swift.Bool",
        "Swift.Character",
        "Swift.Double",
        "Swift.Float",
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.String",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
    ]

    var operands = [ExprSyntax]()
    var symbols = [(TokenSyntax, String)]()
    private var usesElement = false

    init?(_ expression: ExprSyntax, element: IdentifierPatternSyntax) {
        guard collect(expression, element: element), usesElement, symbols.isNotEmpty else { return nil }
    }

    private mutating func collect(_ expression: ExprSyntax, element: IdentifierPatternSyntax) -> Bool {
        if let group = expression.as(TupleExprSyntax.self)?.elements.onlyElement, group.label == nil,
           group.trailingComma == nil {
            return collect(group.expression, element: element)
        }
        operands.append(expression)
        if expression.refers(to: element) {
            usesElement = true
            return true
        }
        if expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
            expression.is(BooleanLiteralExprSyntax.self) ||
            expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil {
            return true
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           ["+", "-", "*", "/", "%", "==", "!=", "<", ">", "<=", ">=", "&&", "||"].contains(token.text) {
            symbols.append((token, token.text + "(_:_:)"))
            return collect(infix.leftOperand, element: element) && collect(infix.rightOperand, element: element)
        }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), ["-", "+", "!"].contains(prefix.operator.text) {
            symbols.append((prefix.operator, prefix.operator.text + "(_:)"))
            return collect(prefix.expression, element: element)
        }
        let member: MemberAccessExprSyntax?
        let suffix: String
        if let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil {
            member = call.calledExpression.as(MemberAccessExprSyntax.self)
            suffix = "()"
        } else {
            member = expression.as(MemberAccessExprSyntax.self)
            suffix = ""
        }
        guard let member, let base = member.base else { return false }
        let token = member.declName.baseName
        let name = token.text + suffix
        guard ["lowercased()", "uppercased()", "count", "isEmpty"].contains(name) else { return false }
        symbols.append((token, name))
        return collect(base, element: element)
    }
}

private extension CodeBlockItemSyntax {
    func canRefer(to name: TokenSyntax) -> Bool {
        let quoting = CharacterSet(charactersIn: "`")
        let unquoted = name.text.trimmingCharacters(in: quoting)
        return tokens(viewMode: .sourceAccurate).contains { token in
            token.tokenKind == .pound || token.text.trimmingCharacters(in: quoting) == unquoted
        }
    }
}

private extension ExprSyntax {
    var isEmptyArrayConstruction: Bool {
        if let literal = `as`(ArrayExprSyntax.self) {
            return literal.elements.isEmpty
        }
        guard let call = `as`(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil
        else { return false }
        return true
    }

    func refers(to pattern: IdentifierPatternSyntax) -> Bool {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return false }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first?.syntax.id == pattern.id
            case .lookForImplicitClosureParameters: continue
            default: return false
            }
        }
        return false
    }
}

private extension URL {
    func standardSymbol(named name: String, offset: Int, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(file: filepath, offset: ByteCount(offset),
                                                           arguments: arguments)
        guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
              info["key.name"]?.isEqualTo(name) == true, info["key.modulename"]?.isEqualTo("Swift") == true
        else { return nil }
        return info["key.usr"] as? String
    }
}
