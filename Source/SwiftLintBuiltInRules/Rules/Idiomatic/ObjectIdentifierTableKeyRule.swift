import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ObjectIdentifierTableKeyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "object_identifier_table_key",
        name: "Object Identifier Table Key",
        description: "Use ObjectIdentifier for the identity keys of this local collection",
        rationale: """
            ObjectIdentifier represents the identity of a living class instance or actor without converting it to
            an unmanaged pointer. This analyzer checks a local set or frequency dictionary built from the elements
            of an array. Only a count or maximum frequency leaves the function. It verifies the collection and its
            operations with the proposed key type before reporting. Persistent identifiers require a separate design.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            final class Item {}
            func unique(_ items: [Item]) -> Int {
                var seen = Set<ObjectIdentifier>()
                for item in items { seen.insert(ObjectIdentifier(item)) }
                return seen.count
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            final class Item {}
            func unique(_ items: [Item]) -> Int {
                var seen = Set<UnsafeMutableRawPointer>()
                for item in items { seen.insert(↓Unmanaged.passUnretained(item).toOpaque()) }
                return seen.count
            }
            """,
            """
            final class Item {}
            func frequency(_ items: [Item]) -> Int? {
                var counts: [UnsafeMutableRawPointer: Int] = [:]
                for item in items { counts[↓Unmanaged.passUnretained(item).toOpaque(), default: 0] += 1 }
                return counts.values.max()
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
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard finder.tables.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.tables.compactMap { table in
            guard table.isIdentityTable(types: types, path: path, arguments: compilerArguments),
                  table.acceptsIdentifier(in: bytes, path: path, arguments: compilerArguments) else { return nil }
            let position = table.address.call.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var tables = [IdentityTable]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let table = IdentityTable(node) {
                tables.append(table)
            }
        }
    }
}

private struct IdentityTable {
    let source: ExprSyntax
    let declaration: TableDeclaration
    let update: TableUpdate
    let address: UnretainedAddress
    let result: [(TokenSyntax, String)]

    init?(_ function: FunctionDeclSyntax) {
        guard let param = function.signature.parameterClause.parameters.onlyElement, param.modifiers.isEmpty,
              let items = function.body?.statements, items.count == 3,
              let node = items.first?.item.as(VariableDeclSyntax.self), let declaration = TableDeclaration(node),
              let loop = items.dropFirst().first?.item.as(ForStmtSyntax.self), loop.whereClause == nil,
              loop.caseKeyword == nil, loop.awaitKeyword == nil,
              let item = loop.pattern.as(IdentifierPatternSyntax.self),
              let array = loop.sequence.as(DeclReferenceExprSyntax.self),
              array.baseName.text == (param.secondName ?? param.firstName).text,
              let element = loop.body.statements.onlyElement?.item.as(ExprSyntax.self),
              let update = TableUpdate(element, table: declaration.name),
              let address = UnretainedAddress(update.key, element: item.identifier),
              let returned = items.last?.item.as(ReturnStmtSyntax.self)?.expression,
              let result = returned.identityTableResult(named: declaration.name) else { return nil }
        source = loop.sequence
        self.declaration = declaration
        self.update = update
        self.address = address
        self.result = result
    }

    func isIdentityTable(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard types[source]?.hasPrefix("Swift.Array<") == true, types[address.call] == "Swift.UnsafeMutableRawPointer",
              types[update.base] == update.type(with: "Swift.UnsafeMutableRawPointer"),
              let pointer = declaration.keyType.lastToken(viewMode: .sourceAccurate),
              pointer.refersToStandardLibrarySymbol(named: "UnsafeMutableRawPointer", in: path,
                                                    compilerArguments: arguments)
        else { return false }
        let original = [
            (address.unmanaged, "Unmanaged"),
            (address.pass, "passUnretained(_:)"),
            (address.opaque, "toOpaque()"),
        ]
        return standard(original, path: path, arguments: arguments) && operationsMatch(path: path, arguments: arguments)
    }

    func acceptsIdentifier(in original: [UInt8], path: URL, arguments: [String]) -> Bool {
        var bytes = original
        let identifier = "Swift.ObjectIdentifier"
        let key = identifier + "(" + address.element.text + ")"
        // Padding keeps every token outside the two edits at its original UTF-8 byte offset.
        for (node, replacement) in [(Syntax(declaration.keyType), identifier), (Syntax(address.call), key)] {
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.endPositionBeforeTrailingTrivia.utf8Offset
            let padding = end - start - replacement.utf8.count
            guard padding >= 0, end <= bytes.count else { return false }
            bytes.replaceSubrange(start..<end, with: Array(replacement.utf8) + Array(repeating: 32, count: padding))
        }
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let offset = address.call.positionAfterSkippingLeadingTrivia.utf8Offset + "Swift.".utf8.count
            let chosen = TokenSyntax.identifier("ObjectIdentifier").with(\.leadingTrivia, .spaces(offset))
            let types = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
            return types[update.base] == update.type(with: "Swift.ObjectIdentifier") &&
                chosen.hasStandardInitializer("init(_:)", usr: "s:SOySOyXlcfc", path: virtual, arguments: inputs) &&
                operationsMatch(path: virtual, arguments: inputs)
        }
    }

    private func operationsMatch(path: URL, arguments: [String]) -> Bool {
        declaration.isEmptyCollection(path: path, arguments: arguments) &&
            standard(update.symbols + result, path: path, arguments: arguments)
    }

    private func standard(_ symbols: [(TokenSyntax, String)], path: URL, arguments: [String]) -> Bool {
        symbols.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }
}

private struct TableDeclaration {
    let name: String
    let keyType: TypeSyntax
    let initialization: TokenSyntax
    let literal: String?

    init?(_ variable: VariableDeclSyntax) {
        guard variable.bindingSpecifier.text == "var", variable.attributes.isEmpty, variable.modifiers.isEmpty,
              let binding = variable.bindings.onlyElement, binding.accessorBlock == nil,
              let label = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let initial = binding.initializer?.value else { return nil }
        name = label.text
        if let type = binding.typeAnnotation?.type {
            if let dictionary = type.as(DictionaryTypeSyntax.self), let value = initial.as(DictionaryExprSyntax.self),
               value.content.as(TokenSyntax.self)?.text == ":" {
                keyType = dictionary.key
                initialization = value.leftSquare
                literal = "init(dictionaryLiteral:)"
            } else {
                guard let set = type.as(IdentifierTypeSyntax.self), set.name.text == "Set",
                      let key = set.genericArgumentClause?.arguments.onlyElement?.argument.as(TypeSyntax.self),
                      let array = initial.as(ArrayExprSyntax.self), array.elements.isEmpty else { return nil }
                keyType = key
                initialization = array.leftSquare
                literal = "init(arrayLiteral:)"
            }
        } else {
            guard let call = initial.as(FunctionCallExprSyntax.self),
                  call.arguments.isEmpty, call.trailingClosure == nil,
                  let generic = call.calledExpression.as(GenericSpecializationExprSyntax.self),
                  let key = generic.genericArgumentClause.arguments.first?.argument.as(TypeSyntax.self),
                  let constructor = generic.expression.lastToken(viewMode: .sourceAccurate),
                  ["Dictionary", "Set"].contains(constructor.text) else { return nil }
            keyType = key
            initialization = constructor
            literal = nil
        }
        guard keyType.lastToken(viewMode: .sourceAccurate)?.text == "UnsafeMutableRawPointer" else { return nil }
    }

    func isEmptyCollection(path: URL, arguments: [String]) -> Bool {
        if let literal {
            return initialization.refersToStandardLibrarySymbol(named: literal, in: path, compilerArguments: arguments)
        }
        return initialization.hasStandardInitializer("init()", path: path, arguments: arguments)
    }
}

private struct TableUpdate {
    let key: ExprSyntax
    let base: ExprSyntax
    let dictionary: Bool
    let symbols: [(TokenSyntax, String)]

    init?(_ expression: ExprSyntax, table: String) {
        if let call = expression.as(FunctionCallExprSyntax.self),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.text == "insert", let target = access.base, target.trimmedDescription == table,
           let arg = call.arguments.onlyElement, arg.label == nil {
            base = target
            key = arg.expression
            dictionary = false
            symbols = [(access.declName.baseName, "insert(_:)")]
        } else {
            guard let addition = expression.as(InfixOperatorExprSyntax.self),
                  let token = addition.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "+=",
                  addition.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "1",
                  let lookup = addition.leftOperand.as(SubscriptCallExprSyntax.self),
                  lookup.calledExpression.trimmedDescription == table, lookup.arguments.count == 2,
                  let first = lookup.arguments.first, first.label == nil, let fallback = lookup.arguments.last,
                  fallback.label?.text == "default",
                  fallback.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "0"
            else { return nil }
            base = lookup.calledExpression
            key = first.expression
            dictionary = true
            symbols = [(lookup.leftSquare, "subscript(_:default:)"), (token, "+=(_:_:)")]
        }
    }

    func type(with key: String) -> String {
        dictionary ? "Swift.Dictionary<" + key + ", Swift.Int>" : "Swift.Set<" + key + ">"
    }
}

private struct UnretainedAddress {
    let call: FunctionCallExprSyntax
    let element: TokenSyntax
    let unmanaged: TokenSyntax
    let pass: TokenSyntax
    let opaque: TokenSyntax

    init?(_ key: ExprSyntax, element: TokenSyntax) {
        guard let outer = key.as(FunctionCallExprSyntax.self), outer.arguments.isEmpty, outer.trailingClosure == nil,
              let member = outer.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "toOpaque",
              let inner = member.base?.as(FunctionCallExprSyntax.self), let arg = inner.arguments.onlyElement,
              arg.label == nil, let reference = arg.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              reference.text == element.text, let unmanaged = inner.calledExpression.as(MemberAccessExprSyntax.self),
              unmanaged.declName.baseName.text == "passUnretained", let type = unmanaged.base,
              ["Unmanaged", "Swift.Unmanaged"].contains(type.trimmedDescription),
              let name = type.lastToken(viewMode: .sourceAccurate) else { return nil }
        call = outer
        self.element = reference
        self.unmanaged = name
        pass = unmanaged.declName.baseName
        opaque = member.declName.baseName
    }
}

private extension ExprSyntax {
    func identityTableResult(named name: String) -> [(TokenSyntax, String)]? {
        if let member = `as`(MemberAccessExprSyntax.self), member.base?.trimmedDescription == name,
           member.declName.baseName.text == "count" {
            return [(member.declName.baseName, "count")]
        }
        guard let call = `as`(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              let maximum = call.calledExpression.as(MemberAccessExprSyntax.self),
              maximum.declName.baseName.text == "max",
              let values = maximum.base?.as(MemberAccessExprSyntax.self), values.declName.baseName.text == "values",
              values.base?.trimmedDescription == name else { return nil }
        return [(maximum.declName.baseName, "max()"), (values.declName.baseName, "values")]
    }
}

private extension TokenSyntax {
    func hasStandardInitializer(_ name: String, usr: String? = nil, path: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
              let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
        else { return false }
        return secondary.contains {
            $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true &&
                $0["key.name"]?.isEqualTo(name) == true && $0["key.modulename"]?.isEqualTo("Swift") == true &&
                (usr == nil || $0["key.usr"] as? String == usr)
        }
    }
}
