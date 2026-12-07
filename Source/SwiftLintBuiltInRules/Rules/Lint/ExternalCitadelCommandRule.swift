import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ExternalCitadelCommandRule: AnalyzerRule {
    var configuration = ExternalCitadelCommandConfiguration()

    static let description = RuleDescription(
        identifier: "external_citadel_command",
        name: "External Citadel Command",
        description: "Review configured external strings passed to Citadel SSH command execution",
        rationale: """
            This analyzer checks Citadel SSHClient executeCommand, executeCommandStream and executeCommandPair
            when a directly passed string or directly interpolated expression resolves to a configured external-source
            USR. Set `external_source_usrs` to
            exact SourceKit USRs for external String variables or zero-argument String providers. The empty default
            makes no assumption about input provenance. The method and source must resolve. Unavailable information
            is skipped. Fixed commands are ignored. Immutable local aliases and direct single-statement local
            wrappers with one parameter are followed. Calls in closures and syntactically dead branches are skipped.
            The containing function or an unknown branch may still never run. Other wrappers,
            transformations, quoting helpers and constant
            command mappings are not followed. Unreported code is not
            necessarily safe. Review the remote shell and its input handling. No correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            "let command = \"ls -la\"".asExample(testOnLinux: false, testOnWindows: false),
        ],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.externalSourceUSRs.isEmpty, let path = file.path, !compilerArguments.isEmpty else {
            return []
        }
        let visitor = CitadelCommandVisitor()
        let candidates = visitor.walk(tree: file.syntaxTree, handler: \.candidates)
        func info(at position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        let bindings = visitor.bindings.reduce(into: [String: CitadelCommandVisitor.Source]()) { result, binding in
            guard let usr = info(at: binding.declaration)?["key.usr"] as? String else { return }
            result[usr] = binding.source
        }
        func isExternal(_ candidateSource: CitadelCommandVisitor.Source, seen: Set<String> = []) -> Bool {
            guard let source = info(at: candidateSource.position), let usr = source["key.usr"] as? String,
                  let type = source["key.typename"] as? String, !seen.contains(usr) else { return false }
            if configuration.externalSourceUSRs.contains(usr) {
                if candidateSource.isCall {
                    return type == "() -> String" || type.hasSuffix(" -> () -> String")
                }
                return type == "String"
            }
            guard !candidateSource.isCall, let binding = bindings[usr] else { return false }
            return isExternal(binding, seen: seen.union([usr]))
        }
        func isMethod(_ position: AbsolutePosition) -> Bool {
            guard let method = info(at: position), let usr = method["key.usr"] as? String,
                  let name = method["key.name"] as? String else { return false }
            return Self.isCitadelCommand(name, usr: usr)
        }
        var violations = candidates.compactMap { candidate -> AbsolutePosition? in
            guard isMethod(candidate.method), candidate.sources.contains(where: { isExternal($0) }) else { return nil }
            return candidate.method
        }
        for wrapper in visitor.wrappers {
            guard isMethod(wrapper.method), let declarationUSR = info(at: wrapper.function)?["key.usr"] as? String,
                  let parameterUSR = info(at: wrapper.parameter)?["key.usr"] as? String,
                  let referenceUSR = info(at: wrapper.reference)?["key.usr"] as? String,
                  parameterUSR == referenceUSR else { continue }
            for call in visitor.localCalls {
                guard info(at: call.function)?["key.usr"] as? String == declarationUSR,
                      isExternal(call.source) else { continue }
                violations.append(call.function)
            }
        }
        return Array(Set(violations)).sorted().map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, byteOffset: ByteCount(position)))
        }
    }

    static func isCitadelCommand(_ name: String, usr: String) -> Bool {
        let prefixes = [
            "executeCommand(_:maxResponseSize:)": "s:7Citadel9SSHClientC14executeCommand",
            "executeCommand(_:maxResponseSize:mergeStreams:inShell:)": "s:7Citadel9SSHClientC14executeCommand",
            "executeCommandStream(_:environment:inShell:)": "s:7Citadel9SSHClientC20executeCommandStream",
            "executeCommandPair(_:inShell:)": "s:7Citadel9SSHClientC18executeCommandPair",
        ]
        guard let prefix = prefixes[name] else { return false }
        return usr.hasPrefix(prefix)
    }
}

private final class CitadelCommandVisitor: SyntaxVisitor {
    typealias Source = (position: AbsolutePosition, isCall: Bool)

    struct Wrapper {
        let function: AbsolutePosition
        let parameter: AbsolutePosition
        let reference: AbsolutePosition
        let method: AbsolutePosition
    }

    private(set) var candidates: [(method: AbsolutePosition, sources: [Source])] = []
    private(set) var bindings: [(declaration: AbsolutePosition, source: Source)] = []
    private(set) var wrappers: [Wrapper] = []
    private(set) var localCalls: [(function: AbsolutePosition, source: Source)] = []

    init() { super.init(viewMode: .sourceAccurate) }

    override func visitPost(_ node: VariableDeclSyntax) {
        guard node.bindingSpecifier.tokenKind == .keyword(.let), node.attributes.isEmpty,
              node.parent?.is(CodeBlockItemSyntax.self) == true else { return }
        for binding in node.bindings {
            guard binding.accessorBlock == nil, let name = binding.pattern.as(IdentifierPatternSyntax.self),
                  let value = binding.initializer?.value, let source = sourcePosition(value) else { continue }
            bindings.append((name.identifier.positionAfterSkippingLeadingTrivia, source))
        }
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if let function = node.calledExpression.as(DeclReferenceExprSyntax.self),
           let argument = node.arguments.onlyElement, argument.label == nil,
           let source = sourcePosition(argument.expression), node.trailingClosure == nil,
           isDirectStatement(node), isEligibleCall(node) {
            localCalls.append((function.baseName.positionAfterSkippingLeadingTrivia, source))
        }
        guard !node.hasError, isDirectStatement(node), isEligibleCall(node),
              let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              ["executeCommand", "executeCommandStream", "executeCommandPair"].contains(member.declName.baseName.text),
              let argument = node.arguments.first,
              argument.label == nil else { return }
        var sources = sourcePosition(argument.expression).map { [$0] } ?? []
        if let literal = argument.expression.as(StringLiteralExprSyntax.self) {
            for segment in literal.segments {
                guard let interpolation = segment.as(ExpressionSegmentSyntax.self),
                      interpolation.expressions.count == 1,
                      let expression = interpolation.expressions.first?.expression,
                      let position = sourcePosition(expression) else { continue }
                sources.append(position)
            }
        }
        guard !sources.isEmpty else { return }
        candidates.append((member.declName.baseName.positionAfterSkippingLeadingTrivia, sources))
        if sources.count == 1, !sources[0].isCall,
           let function = directWrapperFunction(node),
           function.body?.statements.count == 1,
           let parameter = function.signature.parameterClause.parameters.onlyElement,
           parameter.firstName.text == "_", let name = parameter.secondName,
           parameter.type.trimmedDescription == "String" {
            wrappers.append(Wrapper(function: function.name.positionAfterSkippingLeadingTrivia,
                                    parameter: name.positionAfterSkippingLeadingTrivia,
                                    reference: sources[0].position,
                                    method: member.declName.baseName.positionAfterSkippingLeadingTrivia))
        }
    }

    private func isDirectStatement(_ node: FunctionCallExprSyntax) -> Bool {
        var current = node.parent
        while let ancestor = current {
            if let item = ancestor.as(CodeBlockItemSyntax.self) {
                if let variable = item.item.as(VariableDeclSyntax.self),
                   variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
                   let binding = variable.bindings.onlyElement,
                   binding.pattern.is(IdentifierPatternSyntax.self), binding.accessorBlock == nil,
                   let initializer = binding.initializer?.value {
                    return directlyExecutes(initializer, call: node)
                }
                let expression = item.item.as(ReturnStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
                guard let expression else { return false }
                return directlyExecutes(expression, call: node)
            }
            current = ancestor.parent
        }
        return false
    }

    private func isEligibleCall(_ node: FunctionCallExprSyntax) -> Bool {
        var current: Syntax? = Syntax(node)
        var scanExits = true
        while let child = current, let parent = child.parent {
            if scanExits, let item = child.as(CodeBlockItemSyntax.self),
               let list = parent.as(CodeBlockItemListSyntax.self),
               list.prefix(while: { $0.position < item.position }).contains(where: {
                   $0.item.is(ReturnStmtSyntax.self) || $0.item.is(ThrowStmtSyntax.self)
               }) {
                return false
            }
            if parent.is(FunctionDeclSyntax.self) {
                scanExits = false
            }
            if parent.is(ClosureExprSyntax.self) {
                return false
            }
            if let branch = parent.as(IfExprSyntax.self),
               let condition = branch.conditions.onlyElement?.condition.as(BooleanLiteralExprSyntax.self) {
                if child.id == branch.body.id, condition.literal.tokenKind == .keyword(.false) {
                    return false
                }
                if let elseBody = branch.elseBody, child.id == elseBody.id,
                   condition.literal.tokenKind == .keyword(.true) {
                    return false
                }
            }
            current = parent
        }
        return true
    }

    private func directWrapperFunction(_ node: FunctionCallExprSyntax) -> FunctionDeclSyntax? {
        var current = node.parent
        while let ancestor = current {
            if let function = ancestor.as(FunctionDeclSyntax.self) {
                guard let statement = function.body?.statements.onlyElement?.item else { return nil }
                let expression = statement.as(ReturnStmtSyntax.self)?.expression ?? statement.as(ExprSyntax.self)
                guard let expression, directlyExecutes(expression, call: node) else { return nil }
                return function
            }
            current = ancestor.parent
        }
        return nil
    }

    private func directlyExecutes(_ expression: ExprSyntax, call: FunctionCallExprSyntax) -> Bool {
        if let attempt = expression.as(TryExprSyntax.self) {
            return directlyExecutes(attempt.expression, call: call)
        }
        if let awaited = expression.as(AwaitExprSyntax.self) {
            return directlyExecutes(awaited.expression, call: call)
        }
        if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 {
            let elements = Array(sequence.elements)
            guard elements[0].is(DiscardAssignmentExprSyntax.self),
                  elements[1].is(AssignmentExprSyntax.self) else { return false }
            return directlyExecutes(elements[2], call: call)
        }
        return expression.id == call.id
    }

    private func sourcePosition(_ expression: ExprSyntax) -> Source? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return (reference.baseName.positionAfterSkippingLeadingTrivia, false)
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return (member.declName.baseName.positionAfterSkippingLeadingTrivia, false)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil else { return nil }
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            return (reference.baseName.positionAfterSkippingLeadingTrivia, true)
        }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
        return (member.declName.baseName.positionAfterSkippingLeadingTrivia, true)
    }
}
