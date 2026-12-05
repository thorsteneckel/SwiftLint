import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct LocalElementSelfAssignmentRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "local_element_self_assignment",
        name: "Local Element Self-Assignment",
        description: "This assignment copies a local element onto itself",
        rationale: """
            After initializing a local array or tuple from a literal, assigning an element back to itself leaves
            its value unchanged. The analyzer resolves the storage and checks constant, in-bounds indices or tuple
            fields. It requires the declaration and assignment to be consecutive statements and verifies the Swift
            standard library array subscript. An array write can affect buffer identity, so review the assignment
            in context.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f() -> Int { var v = [1, 2]; v[0] = v[1]; return v[0] }",
            "func f(_ i: Int) -> Int { var v = [1, 2]; v[i] = v[i]; return v[0] }",
            "func f() -> Int { var v = [1, 2]; v[2] = v[2]; return v[0] }",
            "func f() -> Int { var v = [1]; let alias = v; v[0] = v[0]; return alias[0] }",
            "func f() -> Int { var v = [1] { didSet { print(v) } }; v[0] = v[0]; return v[0] }",
            """
            extension Array where Element == Int {
                subscript(_ index: Int) -> Int { get { 42 } set { print(newValue) } }
            }
            func f() -> Int { var v = [1]; v[0] = v[0]; return v[0] }
            """,
            "func f(_ v: inout (Int, Int)) { v.0 = v.0 }",
            "func f() -> Int { var v = (a: 1, b: 2); v.a = v.b; return v.a }",
        ]),
        triggeringExamples: #examples([
            "func f() -> Int { var v = [1, 2]; v[0] ↓= v[0]; return v[0] }",
            "func f() -> Int { let i = 1; var v = [1, 2]; v[i] ↓= v[0x1]; return v[1] }",
            "func f() -> Int { var v = (a: 1, b: 2); v.b ↓= v.1; return v.b }",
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
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.candidates)
        guard !candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.compactMap { candidate in
            guard let elementType = types[candidate.assignment.leftOperand], Self.scalarTypes.contains(elementType),
                  types[candidate.assignment.rightOperand] == elementType,
                  candidate.hasStandardAccess(types: types, file: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.assignment.operator.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private static let scalarTypes: Set<String> = [
        "Swift.Bool",
        "Swift.Int",
        "Swift.UInt",
        "Swift.Int8",
        "Swift.UInt8",
        "Swift.Int16",
        "Swift.UInt16",
        "Swift.Int32",
        "Swift.UInt32",
        "Swift.Int64",
        "Swift.UInt64",
        "Swift.Int128",
        "Swift.UInt128",
        "Swift.Float16",
        "Swift.Float",
        "Swift.Double",
        "Swift.Float80",
    ]

    private struct Candidate {
        let assignment: InfixOperatorExprSyntax
        let literal: ExprSyntax
        let subscripts: [SubscriptCallExprSyntax]

        func hasStandardAccess(types: SourceKitExpressionTypes, file: URL, arguments: [String]) -> Bool {
            if subscripts.isEmpty {
                return types[literal]?.hasPrefix("(") == true
            }
            guard types[literal]?.hasPrefix("Swift.Array<") == true else { return false }
            return subscripts.allSatisfy {
                guard let index = $0.arguments.onlyElement?.expression, types[index] == "Swift.Int"
                else { return false }
                return $0.leftSquare.refersToStandardLibrarySymbol(named: "subscript(_:)", in: file,
                                                                   compilerArguments: arguments)
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard node.operator.is(AssignmentExprSyntax.self), let item = node.parent?.as(CodeBlockItemSyntax.self),
                  let statements = item.parent?.as(CodeBlockItemListSyntax.self), !statements.hasError,
                  let index = statements.index(of: item), index != statements.startIndex,
                  let variable = statements[statements.index(before: index)].item.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.tokenKind == .keyword(.var), let binding = variable.plainLocalBinding,
                  let literal = binding.initializer?.value,
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
            else { return }

            if let array = literal.as(ArrayExprSyntax.self),
               let left = node.leftOperand.as(SubscriptCallExprSyntax.self),
               let right = node.rightOperand.as(SubscriptCallExprSyntax.self),
               let index = left.elementIndex(in: pattern), index == right.elementIndex(in: pattern),
               index < array.elements.count {
                candidates.append(Candidate(assignment: node, literal: literal, subscripts: [left, right]))
            } else if let tuple = literal.as(TupleExprSyntax.self), binding.typeAnnotation == nil,
                      let left = node.leftOperand.as(MemberAccessExprSyntax.self),
                      let right = node.rightOperand.as(MemberAccessExprSyntax.self),
                      let field = left.field(in: tuple, of: pattern), field == right.field(in: tuple, of: pattern) {
                candidates.append(Candidate(assignment: node, literal: literal, subscripts: []))
            }
        }
    }
}

private extension VariableDeclSyntax {
    var plainLocalBinding: PatternBindingSyntax? {
        guard attributes.isEmpty, modifiers.isEmpty, let binding = bindings.onlyElement, binding.accessorBlock == nil,
              parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?.is(CodeBlockSyntax.self) == true
        else { return nil }
        return binding
    }
}

private extension SubscriptCallExprSyntax {
    func elementIndex(in pattern: IdentifierPatternSyntax) -> Int? {
        guard calledExpression.localPattern?.id == pattern.id,
              trailingClosure == nil, additionalTrailingClosures.isEmpty,
              let argument = arguments.onlyElement, argument.label == nil else { return nil }
        if let integer = argument.expression.as(IntegerLiteralExprSyntax.self) {
            return integer.representedLiteralValue
        }
        guard let constant = argument.expression.localPattern?.parent?.as(PatternBindingSyntax.self),
              let variable = constant.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let), variable.plainLocalBinding?.id == constant.id
        else { return nil }
        return constant.initializer?.value.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue
    }
}

private extension MemberAccessExprSyntax {
    func field(in tuple: TupleExprSyntax, of pattern: IdentifierPatternSyntax) -> Int? {
        guard base?.localPattern?.id == pattern.id else { return nil }
        let name = declName.baseName
        if let index = Int(name.text), (0..<tuple.elements.count).contains(index) {
            return index
        }
        guard let identifier = Identifier(name)
        else { return nil }
        return tuple.elements.enumerated().first { $0.element.label.flatMap(Identifier.init) == identifier }?.offset
    }
}

private extension ExprSyntax {
    var localPattern: IdentifierPatternSyntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first?.syntax.as(IdentifierPatternSyntax.self)
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}
