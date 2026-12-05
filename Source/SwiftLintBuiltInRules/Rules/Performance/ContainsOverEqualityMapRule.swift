import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ContainsOverEqualityMapRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "contains_over_equality_map",
        name: "Contains Over Equality Map",
        description: "Use contains on the original array to avoid materializing every equality result",
        rationale: """
            Mapping an array to Bool and then searching it for true evaluates every comparison and builds an
            intermediate array. Direct membership can stop at the first match. This analyzer requires the
            actual Swift equality operator on Bool or a fixed-width integer, plus a literal or immutable local
            search value. It verifies the direct contains overload with the original compiler arguments.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func includes(_ values: [Int], _ target: Int) -> Bool { values.contains(target) }",
        ]),
        triggeringExamples: #examples([
            "func includes(_ values: [Int], _ target: Int) -> Bool { values.↓map { $0 == target }.contains(true) }",
            "func includesFalse(_ values: [Bool]) -> Bool { values.↓map { value in false == value }.contains(true) }",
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
        guard finder.searches.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.searches.compactMap { search in
            guard search.supportsMembership(types: types, locals: finder.locals, bytes: bytes,
                                            path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: search.map.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var locals = Set<Int>()
        var searches = [EqualitySearch]()

        override func visitPost(_ node: FunctionParameterSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.type.is(IdentifierTypeSyntax.self) || node.type.is(MemberTypeSyntax.self) else { return }
            locals.insert((node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.bindingSpecifier.text == "let", node.attributes.isEmpty else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                    locals.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let search = EqualitySearch(node) {
                searches.append(search)
            }
        }
    }
}

private struct EqualitySearch {
    static let scalars: Set<String> = [
        "Swift.Bool",
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
    ]

    let call: FunctionCallExprSyntax
    let mapped: FunctionCallExprSyntax
    let source: DeclReferenceExprSyntax
    let element: ExprSyntax
    let target: ExprSyntax
    let map: TokenSyntax
    let equality: TokenSyntax
    let contains: TokenSyntax

    init?(_ call: FunctionCallExprSyntax) {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "contains",
              call.trailingClosure == nil, let arg = call.arguments.onlyElement, arg.label == nil,
              arg.expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true",
              let mapped = member.base?.as(FunctionCallExprSyntax.self), let closure = mapped.equalityClosure,
              let mapping = mapped.calledExpression.as(MemberAccessExprSyntax.self),
              mapping.declName.baseName.text == "map",
              let source = mapping.base?.as(DeclReferenceExprSyntax.self),
              let parameter = closure.equalityParameter, let item = closure.statements.onlyElement?.item,
              let value = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self),
              let compare = value.as(InfixOperatorExprSyntax.self),
              let equality = compare.operator.as(BinaryOperatorExprSyntax.self)?.operator, equality.text == "=="
        else { return nil }
        if compare.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter {
            element = compare.leftOperand
            target = compare.rightOperand
        } else if compare.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter {
            element = compare.rightOperand
            target = compare.leftOperand
        } else {
            return nil
        }
        if let reference = target.as(DeclReferenceExprSyntax.self) {
            guard reference.baseName.text != parameter else { return nil }
        } else if !target.is(IntegerLiteralExprSyntax.self), !target.is(BooleanLiteralExprSyntax.self) {
            return nil
        }
        self.call = call
        self.mapped = mapped
        self.source = source
        map = mapping.declName.baseName
        contains = member.declName.baseName
        self.equality = equality
    }

    func supportsMembership(
        types: SourceKitExpressionTypes,
        locals: Set<Int>,
        bytes: [UInt8],
        path: URL,
        arguments: [String]
    ) -> Bool {
        guard let scalar = types[element], Self.scalars.contains(scalar), types[target] == scalar,
              let array = types[source], ["Swift.Array", "Swift.ArraySlice", "Swift.ContiguousArray"]
                .contains(where: { array == $0 + "<" + scalar + ">" }),
              types[mapped] == "Swift.Array<Swift.Bool>", types[call] == "Swift.Bool",
              [(map, "map(_:)"), (equality, "==(_:_:)"), (contains, "contains(_:)")].allSatisfy({ token, name in
                  token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
              }) else { return false }
        let original: String?
        if let ref = target.as(DeclReferenceExprSyntax.self) {
            let position = ref.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let info = path.membershipReference(at: position, arguments: arguments),
                  info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
                  path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  let offset = info["key.offset"] as? Int64,
                  locals.contains(Int(offset)), let usr = info["key.usr"] as? String else { return false }
            original = usr
        } else {
            original = nil
        }
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        let receiver = source.trimmedDescription + "."
        let prefix = receiver + "contains("
        var edited = bytes
        edited.replaceSubrange(start..<end, with: (prefix + target.trimmedDescription + ")").utf8)
        guard let contents = String(bytes: edited, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let token = TokenSyntax.identifier("contains").with(\.leadingTrivia, .spaces(start + receiver.utf8.count))
            guard token.refersToStandardLibrarySymbol(named: "contains(_:)", in: virtual, compilerArguments: inputs)
            else { return false }
            guard let original else { return true }
            let selected = virtual.membershipReference(at: start + prefix.utf8.count, arguments: inputs)
            return selected?["key.usr"]?.isEqualTo(original) == true
        }
    }
}

private extension FunctionCallExprSyntax {
    var equalityClosure: ClosureExprSyntax? {
        if arguments.isEmpty {
            return trailingClosure
        }
        guard trailingClosure == nil, let arg = arguments.onlyElement, arg.label == nil else { return nil }
        return arg.expression.as(ClosureExprSyntax.self)
    }
}

private extension ClosureExprSyntax {
    var equalityParameter: String? {
        guard let signature else { return "$0" }
        guard signature.capture == nil, signature.attributes.isEmpty, signature.effectSpecifiers == nil
        else { return nil }
        switch signature.parameterClause {
        case let .simpleInput(parameters): return parameters.onlyElement?.name.text
        case let .parameterClause(clause):
            return clause.parameters.onlyElement.map { ($0.secondName ?? $0.firstName).text }
        default: return nil
        }
    }
}

private extension URL {
    func membershipReference(at offset: Int, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}
