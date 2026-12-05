import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PrivateStaticHelperRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "private_static_helper",
        name: "Private Static Helper",
        description: "Make this private scalar helper static and call it through Self",
        rationale: """
            A private helper that only calculates a result from its parameters does not require an instance.
            The analyzer checks a single standard scalar operation in a struct or final class and requires at least
            one direct call. It type-checks a static declaration and its qualified callers, verifying the selected
            declarations. Calls must be standalone or returned directly. Bound values, other receivers and
            protocol conformances are excluded, as are files with declaration attributes or macro expansions.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            struct Limit {
                var minimum: Int
                private func passes(_ value: Int) -> Bool { value > minimum }
                func accepts(_ value: Int) -> Bool { passes(value) }
            }
            """,
            """
            final class Meter {
                private func doubled(_ value: Int) -> Int { value * 2 }
                func operation() -> (Int) -> Int { doubled }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            final class Meter {
                private func ↓doubled(_ value: Int) -> Int { value * 2 }
                func convert(_ value: Int) -> Int { self.doubled(value) }
                func another(_ value: Int) -> Int { doubled(value) }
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
        guard finder.helpers.isNotEmpty, !finder.hasMacro,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.helpers.compactMap { helper in
            let name = helper.method.name
            guard !finder.conformances.contains(helper.owner), !finder.conditionalNames.contains(name.text),
                  helper.verify(finder.references[name.text, default: []], types: types,
                                bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let position = name.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var helpers = [Helper]()
        var references = [String: [DeclReferenceExprSyntax]]()
        var conformances = Set<String>()
        var conditionalNames = Set<String>()
        var hasMacro = false

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let helper = Helper(node) {
                helpers.append(helper)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            references[node.baseName.text, default: []].append(node)
        }

        override func visitPost(_ node: ExtensionDeclSyntax) {
            guard node.inheritanceClause != nil, let name = node.extendedType.lastToken(viewMode: .sourceAccurate)
            else { return }
            conformances.insert(name.text)
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditionalNames.formUnion(node.tokens(viewMode: .sourceAccurate).map(\.text))
        }

        // Macro-generated references are unavailable for a source edit.
        override func visitPost(_: MacroExpansionExprSyntax) { hasMacro = true }

        override func visitPost(_: MacroExpansionDeclSyntax) { hasMacro = true }

        override func visitPost(_ node: AttributeSyntax) {
            if node.parent?.parent?.is(AttributedTypeSyntax.self) == true {
                return
            }
            if node.parent?.parent?.is(ImportDeclSyntax.self) == true {
                return
            }
            hasMacro = true
        }
    }
}

private struct Helper {
    let owner: String
    let method: FunctionDeclSyntax
    let expression: ScalarOperation
    let parameters: [String: Int]

    init?(_ function: FunctionDeclSyntax) {
        guard function.attributes.isEmpty, function.modifiers.map(\.name.text) == ["private"],
              function.signature.effectSpecifiers == nil, function.genericParameterClause == nil,
              function.signature.returnClause != nil,
              let container = function.parent?.parent?.parent?.parent,
              container.parent?.parent?.parent?.is(SourceFileSyntax.self) == true else { return nil }
        if let value = container.as(StructDeclSyntax.self), value.attributes.isEmpty, value.inheritanceClause == nil,
           value.genericParameterClause == nil {
            owner = value.name.text
        } else if let type = container.as(ClassDeclSyntax.self), type.attributes.isEmpty,
                  type.inheritanceClause == nil, type.genericParameterClause == nil,
                  type.modifiers.contains(keyword: .final) {
            owner = type.name.text
        } else {
            return nil
        }
        var names = [String: Int]()
        for param in function.signature.parameterClause.parameters {
            guard param.attributes.isEmpty, param.modifiers.isEmpty, param.defaultValue == nil, param.ellipsis == nil,
                  param.type.is(IdentifierTypeSyntax.self) || param.type.is(MemberTypeSyntax.self) else { return nil }
            let name = param.secondName ?? param.firstName
            names[name.text] = name.offset
        }
        guard let statement = function.body?.statements.onlyElement,
              let value = statement.item.as(ReturnStmtSyntax.self)?.expression ?? statement.item.as(ExprSyntax.self),
              let expression = ScalarOperation(value, parameters: names), expression.locals.isNotEmpty
        else { return nil }
        parameters = names
        self.expression = expression
        method = function
    }

    func verify(
        _ uses: [DeclReferenceExprSyntax],
        types: SourceKitExpressionTypes,
        bytes: [UInt8],
        path: URL,
        arguments: [String]
    ) -> Bool {
        guard expression.operands.allSatisfy({ types[$0].map(ScalarOperation.types.contains) == true }),
              expression.locals.allSatisfy({ local in
                  local.symbol(in: path, arguments: arguments)?.definition == parameters[local.text]
              }),
              let operation = expression.operation.symbol(in: path, arguments: arguments), operation.systemSwift,
              let declaration = method.name.symbol(in: path, arguments: arguments),
              declaration.kind == "source.lang.swift.decl.function.method.instance" else { return false }
        var edits = [Edit(range: method.funcKeyword.offset..<method.funcKeyword.offset, value: "static ")]
        var other = [(Int, String)]()
        var calls = [Int]()
        for use in uses {
            guard let symbol = use.baseName.symbol(in: path, arguments: arguments) else { return false }
            if symbol.usr == declaration.usr {
                guard let edit = use.qualifyDirectCall else { return false }
                edits.append(edit)
                calls.append(use.baseName.offset)
            } else {
                other.append((use.baseName.offset, symbol.usr))
            }
        }
        guard calls.isNotEmpty else { return false }
        var revised = bytes
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            guard edit.range.upperBound <= revised.count else { return false }
            revised.replaceSubrange(edit.range, with: edit.value.utf8)
        }
        guard let source = String(bytes: revised, encoding: .utf8) else { return false }
        func translated(_ offset: Int) -> Int {
            edits.filter { $0.range.upperBound <= offset }.reduce(offset) { $0 + $1.value.utf8.count - $1.range.count }
        }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            func updated(_ offset: Int) -> ResolvedSymbol? {
                ResolvedSymbol(at: translated(offset), path: virtual, arguments: inputs)
            }
            guard let revised = updated(method.name.offset),
                  revised.kind == "source.lang.swift.decl.function.method.static",
                  updated(expression.operation.offset)?.usr == operation.usr else { return false }
            return calls.allSatisfy { updated($0)?.usr == revised.usr } &&
                other.allSatisfy { updated($0.0)?.usr == $0.1 } &&
                expression.locals.allSatisfy { local in
                    parameters[local.text].map { updated(local.offset)?.definition == translated($0) } == true
                }
        }
    }
}

private struct ScalarOperation {
    static let types: Set<String> = [
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.Double",
        "Swift.Float",
        "Swift.Bool",
        "Swift.String",
    ]

    let operation: TokenSyntax
    let operands: [ExprSyntax]
    let locals: [TokenSyntax]

    init?(_ expression: ExprSyntax, parameters: [String: Int]) {
        if let binary = expression.as(InfixOperatorExprSyntax.self),
           let token = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator {
            operation = token
            operands = [binary.leftOperand, binary.rightOperand]
        } else if let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  ["hasPrefix", "hasSuffix"].contains(member.declName.baseName.text),
                  let arg = call.arguments.onlyElement, arg.label == nil {
            operation = member.declName.baseName
            operands = [base, arg.expression]
        } else {
            return nil
        }
        var locals = [TokenSyntax]()
        for operand in operands {
            if let ref = operand.as(DeclReferenceExprSyntax.self)?.baseName, parameters[ref.text] != nil {
                locals.append(ref)
            } else if !operand.is(IntegerLiteralExprSyntax.self), !operand.is(FloatLiteralExprSyntax.self),
                      !operand.is(BooleanLiteralExprSyntax.self),
                      operand.as(StringLiteralExprSyntax.self)?.segments.allSatisfy({
                          $0.is(StringSegmentSyntax.self)
                      }) != true {
                return nil
            }
        }
        self.locals = locals
    }
}

private struct Edit {
    let range: Range<Int>
    let value: String
}

private extension DeclReferenceExprSyntax {
    var qualifyDirectCall: Edit? {
        let called: Syntax
        let edit: Edit
        if let member = parent?.as(MemberAccessExprSyntax.self), member.declName.id == id {
            guard let receiver = member.base?.as(DeclReferenceExprSyntax.self)?.baseName, receiver.text == "self"
            else { return nil }
            called = Syntax(member)
            edit = Edit(range: receiver.offset..<receiver.endPositionBeforeTrailingTrivia.utf8Offset, value: "Self")
        } else {
            called = Syntax(self)
            edit = Edit(range: baseName.offset..<baseName.offset, value: "Self.")
        }
        guard let call = called.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == called.id,
              call.parent?.is(CodeBlockItemSyntax.self) == true || call.parent?.is(ReturnStmtSyntax.self) == true
        else { return nil }
        for ancestor in sequence(first: Syntax(call), next: \.parent) {
            if ancestor.is(ClosureExprSyntax.self) || ancestor.is(DeferStmtSyntax.self) {
                return nil
            }
            if let function = ancestor.as(FunctionDeclSyntax.self) {
                guard function.parent?.is(MemberBlockItemSyntax.self) == true else { return nil }
                return edit
            }
        }
        return nil
    }
}

private struct ResolvedSymbol {
    let usr: String
    let kind: String
    let definition: Int?
    let systemSwift: Bool

    init?(at offset: Int, path: URL, arguments: [String]) {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let usr = info["key.usr"] as? String,
              let kind = info["key.kind"] as? String else { return nil }
        self.usr = usr
        self.kind = kind
        if path.matchesSourceKitFilePath(info["key.filepath"] as? String), let value = info["key.offset"] as? Int64 {
            definition = Int(value)
        } else {
            definition = nil
        }
        systemSwift = info["key.modulename"]?.isEqualTo("Swift") == true &&
            info["key.is_system"]?.isEqualTo(true) == true
    }
}

private extension TokenSyntax {
    var offset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }

    func symbol(in path: URL, arguments: [String]) -> ResolvedSymbol? {
        ResolvedSymbol(at: offset, path: path, arguments: arguments)
    }
}
