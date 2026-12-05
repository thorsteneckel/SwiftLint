import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct PreferStandardSwapRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_standard_swap",
        name: "Prefer Standard Swap",
        description: "Use the standard swap operation for these three statements",
        rationale: """
            Swift.swap exchanges two independent mutable locals. This rule recognizes standard scalar types.
            An array's swapAt method exchanges elements without overlapping inout accesses.
            The analyzer follows an otherwise unused temporary and
            checks that the proposed call resolves to the Swift standard library. For array slots it also verifies
            the original subscripts and that the indices are distinct, since swapAt skips access for equal indices.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func f() {
                var a = 1, b = 2
                let temp = a; a = b; b = temp
                print(temp, a, b)
            }
            """,
            """
            func f(_ index: Int, _ other: Int) {
                var values = [10, 20]
                let temp = values[index]; values[index] = values[other]; values[other] = temp
                print(values)
            }
            """,
            """
            func f() {
                var values = [10, 20]
                let index = { 0 }
                let temp = values[index()]; values[index()] = values[1]; values[1] = temp
                print(values)
            }
            """,
            """
            struct Point {
                var x: Int, y: Int
                mutating func reverse() { let temp = x; x = y; y = temp }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f() {
                var first = 1, second = 2
                ↓let temp = first; first = second; second = temp
                print(first, second)
            }
            """,
            """
            func f() {
                var values = ["one", "two"]
                ↓let temp = values[0]; values[0] = values[1]; values[1] = temp
                print(values)
            }
            """,
            """
            func f(_ first: Int, _ second: Int) {
                var values = [10, 20]
                guard first != second else { return }
                ↓let temp = values[first]; values[first] = values[second]; values[second] = temp
                print(values)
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
        let swaps = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.swaps)
        guard swaps.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return swaps.compactMap { swap in
            guard let call = swap.standardCall(types: types, path: path, arguments: compilerArguments),
                  swap.resolves(call, in: file.contents, path: path, arguments: compilerArguments) else { return nil }
            let reason = "Exchange these values with '\(call.name)'"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: swap.start), reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var swaps = [Swap]()

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard node.count >= 3 else { return }
            for start in node.indices.dropLast(2) {
                if let swap = Swap(items: node, start: start) {
                    swaps.append(swap)
                }
            }
        }
    }
}

private struct Swap {
    struct Call {
        let prefix: String
        let name: String
        let arguments: String
    }

    let start: AbsolutePosition
    let end: AbsolutePosition
    let first: Place
    let second: Place
    let subscripts: [SubscriptCallExprSyntax]
    let inequality: TokenSyntax?

    init?(items: CodeBlockItemListSyntax, start index: CodeBlockItemListSyntax.Index) {
        let middle = items.index(after: index)
        let last = items.index(after: middle)
        guard let temp = items[index].item.as(VariableDeclSyntax.self),
              temp.bindingSpecifier.tokenKind == .keyword(.let),
              temp.attributes.isEmpty, temp.modifiers.isEmpty, let binding = temp.bindings.onlyElement,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              binding.accessorBlock == nil, binding.typeAnnotation == nil,
              let original = binding.initializer?.value, let first = Place(original),
              let replaceFirst = items[middle].assignment, let left = Place(replaceFirst.leftOperand),
              let second = Place(replaceFirst.rightOperand), let replaceSecond = items[last].assignment,
              let right = Place(replaceSecond.leftOperand), first.sameAddress(as: left), second.sameAddress(as: right),
              !first.sameAddress(as: second), replaceSecond.rightOperand.localBinding?.id == binding.id,
              !items[items.index(after: last)...].contains(where: { $0.mentions(name) })
        else { return nil }

        if let source = first.subscriptCall, let destination = second.subscriptCall {
            guard first.binding == second.binding, let leftSubscript = left.subscriptCall,
                  let rightSubscript = right.subscriptCall else { return nil }
            subscripts = [source, leftSubscript, destination, rightSubscript]
            if case let .literal(lhs) = first.index, case let .literal(rhs) = second.index, lhs != rhs {
                inequality = nil
            } else {
                guard let comparison = items.provesDistinct(first.index, second.index, before: index)
                else { return nil }
                inequality = comparison
            }
        } else {
            guard first.subscriptCall == nil, second.subscriptCall == nil else { return nil }
            subscripts = []
            inequality = nil
        }
        self.first = first
        self.second = second
        start = temp.positionAfterSkippingLeadingTrivia
        end = items[last].item.endPositionBeforeTrailingTrivia
    }

    func standardCall(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Call? {
        guard let element = types[first.expression], types[second.expression] == element else { return nil }
        if subscripts.isEmpty {
            let scalars = [
                "Bool",
                "Character",
                "String",
                "Int",
                "UInt",
                "Int8",
                "Int16",
                "Int32",
                "Int64",
                "UInt8",
                "UInt16",
                "UInt32",
                "UInt64",
                "Float",
                "Double",
            ]
            guard scalars.contains(where: { "Swift." + $0 == element }) else { return nil }
            let arguments = "(&\(first.expression.trimmedDescription), &\(second.expression.trimmedDescription))"
            return Call(prefix: "Swift.", name: "swap", arguments: arguments)
        }

        guard subscripts.allSatisfy({ call in
            types[call.calledExpression] == "Swift.Array<\(element)>" &&
                call.leftSquare.refersToStandardLibrarySymbol(named: "subscript(_:)", in: path,
                                                              compilerArguments: arguments)
        }), inequality?.refersToStandardLibrarySymbol(
            named: "!=(_:_:)", in: path, compilerArguments: arguments
        ) != false,
              let source = first.subscriptCall, let lhs = source.arguments.first?.expression,
              let rhs = second.subscriptCall?.arguments.first?.expression else { return nil }
        return Call(prefix: source.calledExpression.trimmedDescription + ".", name: "swapAt",
                    arguments: "(\(lhs.trimmedDescription), \(rhs.trimmedDescription))")
    }

    func resolves(_ call: Call, in source: String, path: URL, arguments: [String]) -> Bool {
        let bytes = source.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start.utf8Offset, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: end.utf8Offset, limitedBy: bytes.endIndex)
        else { return false }
        var contents = source
        contents.replaceSubrange(lower..<upper, with: call.prefix + call.name + call.arguments)
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let offset = ByteCount(start.utf8Offset + call.prefix.utf8.count)
            let request = Request.cursorInfoWithoutSymbolGraph(file: virtual.filepath, offset: offset,
                                                               arguments: inputs)
            guard let symbol = try? request.sendIfNotDisabled() else { return false }
            return symbol["key.is_system"]?.isEqualTo(true) == true &&
                symbol["key.modulename"]?.isEqualTo("Swift") == true &&
                symbol["key.name"]?.isEqualTo(call.name + "(_:_:)") == true
        }
    }
}

private struct Place {
    let expression: ExprSyntax
    let binding: SyntaxIdentifier
    let index: StableIndex?
    let subscriptCall: SubscriptCallExprSyntax?

    init?(_ expression: ExprSyntax) {
        let subscriptCall = expression.as(SubscriptCallExprSyntax.self)
        guard let local = (subscriptCall?.calledExpression ?? expression).localBinding?.as(PatternBindingSyntax.self),
              local.parent?.parent?.as(VariableDeclSyntax.self)?.bindingSpecifier.tokenKind == .keyword(.var)
        else { return nil }
        if let subscriptCall {
            guard let arg = subscriptCall.arguments.onlyElement, arg.label == nil,
                  let index = StableIndex(arg.expression) else { return nil }
            self.index = index
        } else {
            index = nil
        }
        self.expression = expression
        self.binding = local.id
        self.subscriptCall = subscriptCall
    }

    func sameAddress(as other: Self) -> Bool { binding == other.binding && index == other.index }
}

private enum StableIndex: Equatable {
    case literal(Int)
    case binding(SyntaxIdentifier)

    init?(_ expression: ExprSyntax) {
        if let value = expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
            self = .literal(value)
        } else if let local = expression.localBinding {
            if let binding = local.as(PatternBindingSyntax.self) {
                guard binding.parent?.parent?.as(VariableDeclSyntax.self)?.bindingSpecifier.tokenKind == .keyword(.let)
                else { return nil }
                if let value = binding.initializer?.value.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
                    self = .literal(value)
                    return
                }
            }
            self = .binding(local.id)
        } else {
            return nil
        }
    }
}

private extension ExprSyntax {
    var localBinding: Syntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let found = names.first?.syntax else { return nil }
                if let parameter = found.as(FunctionParameterSyntax.self), parameter.attributes.isEmpty,
                   !parameter.type.is(AttributedTypeSyntax.self) {
                    return Syntax(parameter)
                }
                guard let binding = found.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                      binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      variable.attributes.isEmpty, variable.modifiers.isEmpty,
                      let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
                      scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) else { return nil }
                return Syntax(binding)
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}

private extension CodeBlockItemSyntax {
    var assignment: InfixOperatorExprSyntax? {
        guard let assignment = item.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self)
        else { return nil }
        return assignment
    }

    func mentions(_ name: TokenSyntax) -> Bool {
        let quoting = CharacterSet(charactersIn: "`")
        let unquoted = name.text.trimmingCharacters(in: quoting)
        return tokens(viewMode: .sourceAccurate).contains { token in
            token.tokenKind == .pound || token.text.trimmingCharacters(in: quoting) == unquoted
        }
    }
}

private extension CodeBlockItemListSyntax {
    func provesDistinct(_ first: StableIndex?, _ second: StableIndex?, before index: Index) -> TokenSyntax? {
        let conditions: ConditionElementListSyntax?
        if index != startIndex, let previous = self[self.index(before: index)].item.as(GuardStmtSyntax.self) {
            conditions = previous.conditions
        } else if let block = parent?.as(CodeBlockSyntax.self), let conditional = block.parent?.as(IfExprSyntax.self),
                  conditional.body.id == block.id {
            conditions = conditional.conditions
        } else {
            return nil
        }
        guard let expression = conditions?.onlyElement?.condition.as(InfixOperatorExprSyntax.self),
              let operation = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator, operation.text == "!=",
              let left = StableIndex(expression.leftOperand), let right = StableIndex(expression.rightOperand),
              (first == left && second == right) || (first == right && second == left) else { return nil }
        return operation
    }
}
