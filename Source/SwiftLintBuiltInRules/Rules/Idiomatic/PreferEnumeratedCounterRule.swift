import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct PreferEnumeratedCounterRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_enumerated_counter",
        name: "Prefer Enumerated Counter",
        description: "Use enumerated() for this zero-based loop counter",
        rationale: """
            An enumerated sequence supplies a zero-based offset for each element. The analyzer looks for a counter
            initialized immediately before an array, slice or integer range loop and incremented once at its end.
            It recognizes ordinal uses in standard printing, appending and comparison, and checks the proposed
            enumerated() call with the compiler. Actual collection indices, conditional counting, captures and
            counters read after the loop require different handling.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f(_ items: [String]) {
                var offset = 0
                for item in items { print(offset, item); offset += 1 }
                print(offset)
            }
            """,
            """
            func f(_ items: ArraySlice<String>) {
                var offset = 0
                for item in items { print(items[offset], item); offset += 1 }
            }
            """,
            """
            func f(_ items: [Int]) {
                var offset = 0
                for item in items where item > 0 { print(offset, item); offset += 1 }
            }
            """,
            """
            func actions(_ items: [String]) -> [() -> Void] {
                var actions = [() -> Void]()
                var offset = 0
                for item in items { actions.append { print(offset, item) }; offset += 1 }
                return actions
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f(_ items: [String]) {
                ↓var offset = 0
                for item in items { print(offset, item); offset += 1 }
            }
            """,
            """
            func pairs(_ items: [String]) -> [(Int, String)] {
                var pairs = [(Int, String)]()
                ↓var offset = 0
                for item in items { pairs.append((offset, item)); offset += 1 }
                return pairs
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
        let counters = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.counters)
        guard counters.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return counters.compactMap { counter in
            guard counter.isOrdinal(types: types, path: path, arguments: compilerArguments),
                  counter.selectsEnumerated(source: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let position = counter.declaration.bindingSpecifier.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var counters = [Counter]()

        override func visitPost(_ loop: ForStmtSyntax) {
            if let counter = Counter(loop) {
                counters.append(counter)
            }
        }
    }
}

private struct Counter {
    let declaration: VariableDeclSyntax
    let name: TokenSyntax
    let zero: ExprSyntax
    let loop: ForStmtSyntax
    let increment: TokenSyntax
    var uses = [OrdinalUse]()

    init?(_ loop: ForStmtSyntax) {
        guard !loop.hasError, loop.tryKeyword == nil, loop.awaitKeyword == nil, loop.caseKeyword == nil,
              loop.whereClause == nil, loop.typeAnnotation == nil, loop.sequence.is(DeclReferenceExprSyntax.self),
              let item = loop.parent?.as(CodeBlockItemSyntax.self),
              let siblings = item.parent?.as(CodeBlockItemListSyntax.self), let scope = siblings.parent,
              scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self),
              let index = siblings.index(of: item), index != siblings.startIndex else { return nil }
        let previous = siblings.index(before: index)
        guard let declaration = siblings[previous].item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, declaration.bindingSpecifier.tokenKind == .keyword(.var),
              let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let zero = binding.initializer?.value,
              zero.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 0,
              let last = loop.body.statements.last?.item.as(InfixOperatorExprSyntax.self),
              last.leftOperand.refers(to: binding), let increment = last.operator.as(BinaryOperatorExprSyntax.self)?
                  .operator,
              increment.text == "+=", last.rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 1
        else { return nil }
        for statement in loop.body.statements.dropLast() {
            for token in statement.tokens(viewMode: .sourceAccurate) {
                guard !token.interruptsCounting else { return nil }
                if token.matchesCounter(name) {
                    guard let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                          ExprSyntax(reference).refers(to: binding), let use = OrdinalUse(reference, in: loop)
                    else { return nil }
                    uses.append(use)
                }
            }
        }
        guard uses.isNotEmpty,
              !siblings[..<previous].contains(where: { $0.canRefer(to: name) }),
              !siblings[siblings.index(after: index)...].contains(where: { $0.canRefer(to: name) }) else { return nil }
        self.declaration = declaration
        self.name = name
        self.zero = zero
        self.loop = loop
        self.increment = increment
    }

    func isOrdinal(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard types[zero] == "Swift.Int", let sequence = types[loop.sequence],
              sequence.hasPrefix("Swift.Array<") || sequence.hasPrefix("Swift.ArraySlice<") ||
                  ["Swift.Range<Swift.Int>", "Swift.ClosedRange<Swift.Int>"].contains(sequence),
              increment.refersToStandardLibrarySymbol(named: "+=(_:_:)", in: path, compilerArguments: arguments)
        else { return false }
        return uses.allSatisfy { use in
            if let base = use.array, types[base]?.hasPrefix("Swift.Array<") != true {
                return false
            }
            return use.token.refersToStandardLibrarySymbol(named: use.symbol, in: path, compilerArguments: arguments)
        }
    }

    func selectsEnumerated(source: String, path: URL, arguments: [String]) -> Bool {
        let start = declaration.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = loop.endPositionBeforeTrailingTrivia.utf8Offset
        let bytes = source.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex) else { return false }
        let prefix = "for (\(name.text), \(loop.pattern.trimmedDescription)) in \(loop.sequence.trimmedDescription)."
        let body = loop.body.with(\.statements, CodeBlockItemListSyntax(loop.body.statements.dropLast()))
        var contents = source
        contents.replaceSubrange(lower..<upper, with: prefix + "enumerated() " + body.trimmedDescription)
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let offset = ByteCount(start + prefix.utf8.count)
            let cursor = Request.cursorInfoWithoutSymbolGraph(file: virtual.filepath, offset: offset, arguments: inputs)
            guard let symbol = try? cursor.sendIfNotDisabled() else { return false }
            return symbol["key.is_system"]?.isEqualTo(true) == true &&
                symbol["key.modulename"]?.isEqualTo("Swift") == true &&
                symbol["key.name"]?.isEqualTo("enumerated()") == true
        }
    }
}

private struct OrdinalUse {
    let token: TokenSyntax
    let symbol: String
    var array: ExprSyntax?

    init?(_ reference: DeclReferenceExprSyntax, in loop: ForStmtSyntax) {
        if let comparison = reference.parent?.as(InfixOperatorExprSyntax.self),
           let branch = comparison.parent?.as(ConditionElementSyntax.self)?.parent?.parent?.as(IfExprSyntax.self),
           branch.parent?.as(ExpressionStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self)?
               .executesDirectly(in: loop) == true,
           let operation = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           ["==", "!=", "<", ">", "<=", ">="].contains(operation.text) {
            let other = comparison.leftOperand.id == reference.id ? comparison.rightOperand : comparison.leftOperand
            guard other.is(IntegerLiteralExprSyntax.self) else { return nil }
            token = operation
            symbol = operation.text + "(_:_:)"
            return
        }
        guard let argument = reference.parent?.as(LabeledExprSyntax.self), argument.label == nil else { return nil }
        let owner = argument.parent?.parent
        let call: FunctionCallExprSyntax?
        if let tuple = owner?.as(TupleExprSyntax.self) {
            call = tuple.parent?.as(LabeledExprSyntax.self)?.parent?.parent?.as(FunctionCallExprSyntax.self)
        } else {
            call = owner?.as(FunctionCallExprSyntax.self)
        }
        guard let call, call.parent?.as(CodeBlockItemSyntax.self)?.executesDirectly(in: loop) == true
        else { return nil }
        let member = call.calledExpression.as(MemberAccessExprSyntax.self)
        guard let name = member?.declName.baseName ?? call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName
        else { return nil }
        token = name
        switch name.text {
        case "print": symbol = "print(_:separator:terminator:)"
        case "append":
            guard let base = member?.base else { return nil }
            array = base
            symbol = "append(_:)"
        default: return nil
        }
    }
}

private extension ExprSyntax {
    func refers(to binding: PatternBindingSyntax) -> Bool {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return false }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first?.syntax.id == binding.pattern.id
            case .lookForImplicitClosureParameters: continue
            default: return false
            }
        }
        return false
    }
}

private extension CodeBlockItemSyntax {
    func executesDirectly(in loop: ForStmtSyntax) -> Bool {
        var current = self
        while let block = current.parent?.parent?.as(CodeBlockSyntax.self) {
            if block.id == loop.body.id {
                return true
            }
            guard let branch = block.parent?.as(IfExprSyntax.self),
                  let statement = branch.parent?.as(ExpressionStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self)
            else { return false }
            current = statement
        }
        return false
    }

    func canRefer(to name: TokenSyntax) -> Bool {
        tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .pound || $0.matchesCounter(name) }
    }
}

private extension TokenSyntax {
    var interruptsCounting: Bool {
        switch tokenKind {
        case .keyword(.continue), .keyword(.break), .keyword(.return), .keyword(.throw), .keyword(.try),
             .keyword(.await), .keyword(.yield), .keyword(.defer), .pound, .poundIf: true
        default: false
        }
    }

    func matchesCounter(_ name: TokenSyntax) -> Bool {
        let quoting = CharacterSet(charactersIn: "`")
        return text.trimmingCharacters(in: quoting) == name.text.trimmingCharacters(in: quoting)
    }
}
