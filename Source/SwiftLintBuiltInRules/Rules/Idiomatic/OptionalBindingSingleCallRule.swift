import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct OptionalBindingSingleCallRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "optional_binding_single_call",
        name: "Optional Binding Single Call",
        description: "Use optional chaining for this single Void method call",
        rationale: """
            Optional chaining evaluates the receiver once and skips the call and its arguments when the receiver is nil.
            A single-use binding on a stable local optional can therefore be expressed directly.
            The analyzer checks the unwrapped type and that the chained call resolves to the same instance method.
            Error handling and other work performed in either branch can make the binding useful.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            struct Sink { func flush() {} }
            func f(_ sink: Sink?) {
                if let sink { sink.flush() } else { print("missing") }
            }
            """,
            """
            struct Sink { func flush() {} }
            func f(_ get: () -> Sink?) {
                if let sink = get() { sink.flush() }
            }
            """,
            """
            struct Sink { func send(_ other: Sink) {} }
            func f(_ sink: Sink?) {
                if let sink { sink.send(sink) }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            struct Sink { func flush() {} }
            func f(_ sink: Sink?) { ↓if let sink { sink.flush() } }
            """,
            """
            struct Sink { func send(_ value: Int) throws {} }
            func f(_ sink: Sink?, _ next: () -> Int) throws {
                ↓if let output = sink { try output.send(next()) }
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
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.sites.compactMap { site in
            guard let proposal = site.chainedCall(types: types, source: file.contents, path: path,
                                                  arguments: compilerArguments) else { return nil }
            let reason = "Call '\(proposal)' using optional chaining"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: site.position), reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: IfExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct Site {
    let node: IfExprSyntax
    let body: ExprSyntax
    let call: FunctionCallExprSyntax
    let base: DeclReferenceExprSyntax
    let method: TokenSyntax
    let sourceName: TokenSyntax

    var position: AbsolutePosition { node.ifKeyword.positionAfterSkippingLeadingTrivia }

    init?(_ node: IfExprSyntax) {
        guard node.elseBody == nil, !node.hasError,
              node.parent?.as(ExpressionStmtSyntax.self)?.parent?.is(CodeBlockItemSyntax.self) == true,
              let binding = node.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.let), binding.typeAnnotation == nil,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
              let expression = node.body.statements.onlyElement?.item.as(ExprSyntax.self),
              let call = expression.instanceCall, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(DeclReferenceExprSyntax.self),
              base.baseName.declaration(at: base.baseName)?.id == pattern.id else { return nil }
        let source: TokenSyntax
        if let initializer = binding.initializer {
            guard let ref = initializer.value.as(DeclReferenceExprSyntax.self) else { return nil }
            source = ref.baseName
        } else {
            source = pattern.identifier
        }
        guard source.isStable(at: node.ifKeyword), !call.usesBindingOutsideReceiver(pattern.identifier, base: base)
        else { return nil }
        self.node = node
        self.call = call
        body = expression
        self.base = base
        method = member.declName.baseName
        sourceName = source
    }

    func chainedCall(types: SourceKitExpressionTypes, source: String, path: URL, arguments: [String]) -> String? {
        let start = position.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        let baseStart = base.positionAfterSkippingLeadingTrivia.utf8Offset
        let baseEnd = base.endPositionBeforeTrailingTrivia.utf8Offset
        let originalMethod = method.positionAfterSkippingLeadingTrivia.utf8Offset
        guard types[call] == "()", let wrapped = types[base],
              let symbol = path.method(at: originalMethod, arguments: arguments),
              let prefix = source[bytes: body.positionAfterSkippingLeadingTrivia.utf8Offset..<baseStart],
              let suffix = source[bytes: baseEnd..<body.endPositionBeforeTrailingTrivia.utf8Offset],
              let preceding = source[bytes: 0..<start], let following = source[bytes: end..<source.utf8.count]
        else { return nil }
        let replacement = prefix + sourceName.text + "?" + suffix
        let contents = preceding + replacement + following
        let inputStart = start + prefix.utf8.count
        let inputEnd = inputStart + sourceName.text.utf8.count
        let methodOffset = inputEnd + 1 + originalMethod - baseEnd
        let valid = path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            guard virtual.method(at: methodOffset, arguments: inputs) == symbol else { return false }
            let proposedTypes = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
            return proposedTypes[inputStart..<inputEnd] == "Swift.Optional<\(wrapped)>"
        }
        return valid ? sourceName.text + "?." + method.text : nil
    }
}

private extension ExprSyntax {
    var instanceCall: FunctionCallExprSyntax? {
        if let attempt = `as`(TryExprSyntax.self) {
            guard attempt.questionOrExclamationMark == nil else { return nil }
            return attempt.expression.instanceCall
        }
        if let wait = `as`(AwaitExprSyntax.self) {
            return wait.expression.instanceCall
        }
        return `as`(FunctionCallExprSyntax.self)
    }
}

private extension FunctionCallExprSyntax {
    func usesBindingOutsideReceiver(_ name: TokenSyntax, base: DeclReferenceExprSyntax) -> Bool {
        let quotes = CharacterSet(charactersIn: "`")
        let unquoted = name.text.trimmingCharacters(in: quotes)
        return tokens(viewMode: .sourceAccurate).contains { token in
            if [.pound, .poundIf].contains(token.tokenKind) {
                return true
            }
            guard token.id != base.baseName.id, case .identifier = token.tokenKind else { return false }
            return token.text.trimmingCharacters(in: quotes) == unquoted
        }
    }
}

private extension TokenSyntax {
    func declaration(at use: TokenSyntax) -> Syntax? {
        guard let identifier = Identifier(self) else { return nil }
        for result in use.lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax) }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    func isStable(at use: TokenSyntax) -> Bool {
        guard let found = declaration(at: use) else { return false }
        if let parameter = found.as(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
        }
        guard let binding = found.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
              variable.modifiers.isEmpty,
              let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent else { return false }
        return scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self)
    }
}

private extension URL {
    func method(at position: Int, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(position), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.function.method.instance") == true else { return nil }
        return info["key.usr"] as? String
    }
}

private extension String {
    subscript(bytes range: Range<Int>) -> String? {
        guard let start = utf8.index(utf8.startIndex, offsetBy: range.lowerBound, limitedBy: utf8.endIndex),
              let end = utf8.index(start, offsetBy: range.count, limitedBy: utf8.endIndex) else { return nil }
        return String(bytes: utf8[start..<end], encoding: .utf8)
    }
}
