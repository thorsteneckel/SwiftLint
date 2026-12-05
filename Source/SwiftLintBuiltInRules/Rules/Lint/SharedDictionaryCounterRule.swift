import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SharedDictionaryCounterRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "shared_dictionary_counter",
        name: "Shared Dictionary Counter",
        description: "These dictionary keys share the counter whose original value is expected here",
        rationale: """
            Assigning one class instance to different dictionary keys preserves its identity. Incrementing its
            counter through either key changes what both keys observe. Create independent values for independent
            counters, or account for sharing in the assertion. This analyzer checks a freshly constructed final
            class with one stored integer field and an explicit expectation of its original value.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            final class Counter { var value = 0 }
            func check() {
                let first = Counter()
                let counters = ["first": first, "second": Counter()]
                counters["first"]?.value += 1
                assert(counters["second"]?.value == 0)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            final class Counter { var value = 0 }
            func check() {
                let initial = Counter()
                let counters = ["first": initial, "second": initial]
                counters["first"]?.value += 1
                assert(↓counters["second"]?.value == 0)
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
        guard finder.candidates.isNotEmpty, finder.fields.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(finder.fields, types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.read.base.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var fields = [Int: CounterField]()
        var candidates = [CounterExpectation]()

        override func visitPost(_ node: ClassDeclSyntax) {
            if let field = CounterField(node) {
                fields[node.name.offset] = field
            }
        }

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            for index in node.indices {
                if let candidate = CounterExpectation(node[index...].prefix(5)) {
                    candidates.append(candidate)
                }
            }
        }
    }
}

private struct CounterField {
    let name: TokenSyntax
    let zero: ExprSyntax

    init?(_ type: ClassDeclSyntax) {
        let access = ["private", "fileprivate", "internal", "package", "public"]
        guard type.attributes.isEmpty, type.inheritanceClause == nil, type.genericParameterClause == nil,
              type.modifiers.contains(keyword: .final), let member = type.memberBlock.members.onlyElement,
              let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
              variable.modifiers.allSatisfy({ access.contains($0.name.text) }),
              variable.bindingSpecifier.text == "var", let binding = variable.bindings.onlyElement,
              binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let initial = binding.initializer?.value,
              initial.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 0
        else { return nil }
        self.name = name
        zero = initial
    }
}

private struct CounterExpectation {
    let constructor: TokenSyntax
    let allocation: FunctionCallExprSyntax
    let prototype: TokenSyntax
    let dictionary: TokenSyntax
    let entries: [(String, TokenSyntax)]
    let write: KeyedCounter
    let read: KeyedCounter
    let snapshot: KeyedCounter?
    let previous: (TokenSyntax, TokenSyntax)?
    let operations: [(TokenSyntax, String)]

    init?(_ window: Slice<CodeBlockItemListSyntax>) {
        var items = window.makeIterator()
        guard let (prototype, initial) = items.next()?.localValue,
              let allocation = initial.as(FunctionCallExprSyntax.self), allocation.arguments.isEmpty,
              let constructor = allocation.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
              let (dictionary, mapping) = items.next()?.localValue, let table = mapping.as(DictionaryExprSyntax.self),
              let pairs = table.content.as(DictionaryElementListSyntax.self), pairs.count == 2,
              let next = items.next() else { return nil }
        let entries = pairs.compactMap { entry -> (String, TokenSyntax)? in
            guard let key = entry.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let object = entry.value.as(DeclReferenceExprSyntax.self)?.baseName,
                  object.text == prototype.text else { return nil }
            return (key, object)
        }
        guard entries.count == 2, entries[0].0 != entries[1].0 else { return nil }
        let changed: CodeBlockItemSyntax?
        let saved: (TokenSyntax, KeyedCounter)?
        if let (label, original) = next.localValue, let snapshot = KeyedCounter(original) {
            saved = (label, snapshot)
            changed = items.next()
        } else {
            saved = nil
            changed = next
        }
        guard let update = changed?.item.as(InfixOperatorExprSyntax.self), let write = KeyedCounter(update.leftOperand),
              let operation = update.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+=", "&+="].contains(operation.text),
              update.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "1",
              let assertion = items.next()?.item.as(FunctionCallExprSyntax.self),
              let function = assertion.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["assert", "precondition"].contains(function.text),
              let condition = assertion.arguments.first?.expression.as(InfixOperatorExprSyntax.self),
              let equality = condition.operator.as(BinaryOperatorExprSyntax.self)?.operator, equality.text == "==",
              let read = KeyedCounter(condition.leftOperand), write.key != read.key,
              Set(entries.map(\.0)) == Set([write.key, read.key]) else { return nil }
        if let saved {
            guard saved.1.key == read.key, let ref = condition.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName,
                  ref.text == saved.0.text else { return nil }
            previous = (ref, saved.0)
        } else {
            guard condition.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" else { return nil }
            previous = nil
        }
        self.prototype = prototype
        self.allocation = allocation
        self.constructor = constructor
        self.dictionary = dictionary
        self.entries = entries
        self.write = write
        self.read = read
        snapshot = saved?.1
        operations = [
            (operation, operation.text + "(_:_:)"),
            (equality, "==(_:_:)"),
            (function, function.text + "(_:_:file:line:)"),
            (table.leftSquare, "init(dictionaryLiteral:)"),
        ]
    }

    func matches(
        _ fields: [Int: CounterField], types: SourceKitExpressionTypes, path: URL, arguments: [String]
    ) -> Bool {
        guard let type = constructor.localSymbol(in: path, arguments: arguments), let field = fields[type.offset],
              type.info["key.kind"]?.isEqualTo("source.lang.swift.ref.class") == true,
              let constructors = type.info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]],
              constructors.contains(where: {
                  $0["key.name"]?.isEqualTo("init()") == true && $0["key.is_synthesized"]?.isEqualTo(true) == true
              }),
              types[field.zero] == "Swift.Int", let value = types[allocation],
              entries.allSatisfy({ $0.1.localSymbol(in: path, arguments: arguments)?.offset == prototype.offset }),
              operations.allSatisfy({ token, name in
                  token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
              })
        else { return false }
        if let previous, previous.0.localSymbol(in: path, arguments: arguments)?.offset != previous.1.offset {
            return false
        }
        return ([write, read] + [snapshot].compactMap(\.self)).allSatisfy { counter in
            counter.base.baseName.localSymbol(in: path, arguments: arguments)?.offset == dictionary.offset &&
                types[counter.base] == "Swift.Dictionary<Swift.String, " + value + ">" &&
                counter.field.localSymbol(in: path, arguments: arguments)?.offset == field.name.offset &&
                counter.bracket.refersToStandardLibrarySymbol(named: "subscript(_:)", in: path,
                                                              compilerArguments: arguments)
        }
    }
}

private struct KeyedCounter {
    let base: DeclReferenceExprSyntax
    let bracket: TokenSyntax
    let field: TokenSyntax
    let key: String

    init?(_ expression: ExprSyntax) {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let optional = member.base?.as(OptionalChainingExprSyntax.self),
              let lookup = optional.expression.as(SubscriptCallExprSyntax.self),
              let base = lookup.calledExpression.as(DeclReferenceExprSyntax.self),
              let argument = lookup.arguments.onlyElement, argument.label == nil,
              let key = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        else { return nil }
        self.base = base
        self.key = key
        field = member.declName.baseName
        bracket = lookup.leftSquare
    }
}

private extension CodeBlockItemSyntax {
    var localValue: (TokenSyntax, ExprSyntax)? {
        guard let variable = item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "let",
              variable.attributes.isEmpty, variable.modifiers.isEmpty, let binding = variable.bindings.onlyElement,
              binding.accessorBlock == nil, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let value = binding.initializer?.value else { return nil }
        return (name, value)
    }
}

private extension TokenSyntax {
    var offset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }

    func localSymbol(in path: URL, arguments: [String]) -> (offset: Int, info: [String: any SourceKitRepresentable])? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64 else { return nil }
        return (Int(offset), info)
    }
}
