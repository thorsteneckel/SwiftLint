import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ReusedAnyIteratorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "reused_any_iterator",
        name: "Reused AnyIterator",
        description: "The previous array construction exhausted this AnyIterator",
        rationale: """
            Copies of a Swift AnyIterator share iteration state. Constructing an Array consumes the iterator to its end,
            so a second construction reads no elements. Reuse an existing bounded snapshot, restart from a repeatable
            source, or process the stream in one pass. The analyzer checks adjacent materializations of the same
            immutable iterator binding or its aliases. Independently constructed iterators and collections are excluded.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func copies(_ values: [Int]) -> ([Int], [Int]) { (Array(values), Array(values)) }
            """,
            """
            func copies(_ values: [Int]) -> ([Int], [Int]) {
                let left = AnyIterator(values.makeIterator()), right = AnyIterator(values.makeIterator())
                return (Array(left), Array(right))
            }
            """,
            """
            func copies(_ values: [Int]) -> ([Int], [Int]) {
                let iterator = values.makeIterator()
                return (Array(iterator), Array(iterator))
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func copies(_ iterator: AnyIterator<Int>) -> ([Int], [Int]) {
                let first = Array(iterator)
                let second = Array(↓iterator)
                return (first, second)
            }
            """,
            """
            func copies(_ iterator: AnyIterator<String>) -> ([String], [String]) {
                let alias = iterator
                return (Array(iterator), Array(↓alias))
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.pairs.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.pairs.compactMap { first, second in
            guard let left = first.identity(bindings: visitor.bindings, types: types, path: path,
                                            arguments: compilerArguments),
                  let right = second.identity(bindings: visitor.bindings, types: types, path: path,
                                              arguments: compilerArguments), left == right else { return nil }
            let location = Location(file: file, position: second.iterator.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var pairs = [(Drain, Drain)]()
        var bindings = [Int: Binding]()

        override func visitPost(_ node: FunctionParameterSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty, !node.type.is(AttributedTypeSyntax.self)
            else { return }
            bindings[(node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset] = .value
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.bindingSpecifier.text == "let", node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?.is(CodeBlockSyntax.self) == true
            else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let initializer = binding.initializer?.value else { continue }
                let alias = initializer.as(DeclReferenceExprSyntax.self)
                bindings[name.positionAfterSkippingLeadingTrivia.utf8Offset] = alias.map(Binding.alias) ?? .value
            }
        }

        override func visitPost(_ node: TupleExprSyntax) {
            let drains = node.elements.map { Drain($0.expression) }
            for (prev, next) in zip(drains, drains.dropFirst()) {
                if let prev, let next {
                    pairs.append((prev, next))
                }
            }
        }

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard node.parent?.is(CodeBlockSyntax.self) == true || node.parent?.is(ClosureExprSyntax.self) == true
            else { return }
            var previous: Drain?
            for item in node {
                if let declaration = item.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                   declaration.modifiers.isEmpty {
                    for binding in declaration.bindings {
                        let value = binding.accessorBlock == nil ? binding.initializer?.value : nil
                        let current = value.flatMap(Drain.init)
                        if let previous, let current {
                            pairs.append((previous, current))
                        }
                        previous = current
                    }
                } else {
                    if let previous, let returned = item.item.as(ReturnStmtSyntax.self)?.expression,
                       let current = Drain(returned) {
                        pairs.append((previous, current))
                    }
                    previous = nil
                }
            }
        }
    }
}

private enum Binding {
    case value
    case alias(DeclReferenceExprSyntax)
}

private struct Drain {
    let constructor: TokenSyntax
    let iterator: DeclReferenceExprSyntax
    let call: FunctionCallExprSyntax

    init?(_ expression: ExprSyntax) {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let argument = call.arguments.onlyElement, argument.label == nil,
              let source = argument.expression.as(DeclReferenceExprSyntax.self) else { return nil }
        let called = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? call.calledExpression
        guard let token = called.as(DeclReferenceExprSyntax.self)?.baseName ??
                  called.as(MemberAccessExprSyntax.self)?.declName.baseName,
              ["Array", "init"].contains(token.text) else { return nil }
        constructor = token
        iterator = source
        self.call = call
    }

    func identity(bindings: [Int: Binding], types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Int? {
        let prefix = "Swift.AnyIterator<"
        guard let type = types[iterator], type.hasPrefix(prefix), type.last == ">",
              types[call] == "Swift.Array<" + type.dropFirst(prefix.count),
              isNativeArrayConstruction(path: path, arguments: arguments),
              var offset = iterator.baseName.localDeclaration(in: path, arguments: arguments), bindings[offset] != nil
        else { return nil }
        var seen = Set<Int>()
        while case let .alias(source) = bindings[offset] {
            guard seen.insert(offset).inserted else { return nil }
            guard types[source] == type, let next = source.baseName.localDeclaration(in: path, arguments: arguments),
                  bindings[next] != nil else { break }
            offset = next
        }
        return offset
    }

    private func isNativeArrayConstruction(path: URL, arguments: [String]) -> Bool {
        guard let info = constructor.cursor(in: path, arguments: arguments) else { return false }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([info] + secondary).contains { candidate in
            candidate["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true &&
                candidate["key.name"]?.isEqualTo("init(_:)") == true &&
                candidate["key.is_system"]?.isEqualTo(true) == true &&
                candidate["key.modulename"]?.isEqualTo("Swift") == true &&
                (candidate["key.usr"] as? String)?.hasPrefix("s:Sa") == true
        }
    }
}

private extension TokenSyntax {
    func localDeclaration(in path: URL, arguments: [String]) -> Int? {
        guard let info = cursor(in: path, arguments: arguments),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let declaration = info["key.offset"] as? Int64 else { return nil }
        return Int(declaration)
    }

    func cursor(in path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        ).sendIfNotDisabled()
    }
}
