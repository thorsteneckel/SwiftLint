import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Shared bounded analysis for SQLKit construction and raw-use advisories.
struct SQLKitExternalFlow {
    let file: SwiftLintFile
    let compilerArguments: [String]
    let sourceUSRs: Set<String>
    let sinkUSRs: Set<String>

    private static let executionMethods: Set<String> = [
        "run()",
        "run(_:)",
        "run(decoding:_:)",
        "run(decoding:prefix:keyDecodingStrategy:userInfo:_:)",
        "run(decoding:with:_:)",
        "all()",
        "all(decoding:)",
        "all(decoding:with:)",
        "all(decoding:prefix:keyDecodingStrategy:userInfo:)",
        "all(decodingColumn:as:)",
        "first()",
        "first(decoding:)",
        "first(decoding:with:)",
        "first(decoding:prefix:keyDecodingStrategy:userInfo:)",
        "first(decodingColumn:as:)",
    ]

    struct Classification {
        let sink: AbsolutePosition
        let assembly: AbsolutePosition?
    }

    func assemblyPositions() -> [AbsolutePosition] {
        Array(Set(classifications().compactMap(\.assembly))).sorted()
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func classifications() -> [Classification] {
        guard let path = file.path, !compilerArguments.isEmpty else { return [] }
        let visitor = SQLKitFlowVisitor()
        visitor.walk(file.syntaxTree)

        func info(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        var bindings: [String: ExprSyntax] = [:]
        for binding in visitor.bindings {
            if let usr = info(binding.position)?["key.usr"] as? String {
                bindings[usr] = binding.expression
            }
        }
        enum Trace {
            case external
            case assembly(AbsolutePosition)
        }
        // swiftlint:disable:next cyclomatic_complexity
        func source(_ expression: ExprSyntax, visited: Set<String>) -> Trace? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                guard let resolved = info(reference.baseName.positionAfterSkippingLeadingTrivia),
                      let usr = resolved["key.usr"] as? String else { return nil }
                if sourceUSRs.contains(usr), let type = resolved["key.typename"] as? String,
                   type == "String" || type == "SQLQueryString" {
                    return .external
                }
                guard !visited.contains(usr), let value = bindings[usr] else { return nil }
                return source(value, visited: visited.union([usr]))
            }
            if let call = expression.as(FunctionCallExprSyntax.self) {
                guard let constructor = call.calledExpression.as(DeclReferenceExprSyntax.self),
                      constructor.baseName.text == "SQLQueryString", call.arguments.count == 1,
                      let initializer = info(constructor.baseName.positionAfterSkippingLeadingTrivia),
                      let initializerUSR = initializer["key.usr"] as? String,
                      initializerUSR.hasPrefix("s:6SQLKit14SQLQueryStringV"),
                      let argument = call.arguments.first, argument.label == nil else { return nil }
                return source(argument.expression, visited: visited)
            }
            if let literal = expression.as(StringLiteralExprSyntax.self) {
                for segment in literal.segments {
                    guard let interpolation = segment.as(ExpressionSegmentSyntax.self),
                          interpolation.expressions.count == 1, let element = interpolation.expressions.first,
                          element.label == nil || element.label?.text == "unsafeRaw" || element.label?.text == "raw",
                          let interpolationInfo = info(interpolation.leftParen.positionAfterSkippingLeadingTrivia),
                          let interpolationUSR = interpolationInfo["key.usr"] as? String,
                          [
                              "s:6SQLKit14SQLQueryStringV19appendInterpolation9unsafeRawySS_tF",
                              "s:6SQLKit14SQLQueryStringV19appendInterpolation3rawySS_tF",
                              "s:6SQLKit14SQLQueryStringV19appendInterpolationyySSF",
                          ].contains(interpolationUSR),
                          interpolationInfo["key.modulename"] as? String == "SQLKit",
                          source(element.expression, visited: visited) != nil else { continue }
                    return .assembly(literal.positionAfterSkippingLeadingTrivia)
                }
                return nil
            }
            if let sequence = expression.as(SequenceExprSyntax.self) {
                let elements = Array(sequence.elements)
                guard elements.count >= 3, elements.enumerated().allSatisfy({ index, element in
                    if index.isMultiple(of: 2) {
                        return true
                    }
                    guard let operation = element.as(BinaryOperatorExprSyntax.self), operation.operator.text == "+",
                          let resolved = info(operation.operator.positionAfterSkippingLeadingTrivia),
                          resolved["key.usr"] as? String == "s:SS1poiyS2S_SStFZ",
                          let system = resolved["key.is_system"], system.isEqualTo(true) else { return false }
                    return true
                }) else { return nil }
                return elements.enumerated().contains(where: { index, element in
                    index.isMultiple(of: 2) && source(element, visited: visited) != nil
                }) ? .assembly(sequence.positionAfterSkippingLeadingTrivia) : nil
            }
            return nil
        }
        var executed: Set<AbsolutePosition> = []
        for terminal in visitor.terminals {
            guard let run = info(terminal.position), let runUSR = run["key.usr"] as? String,
                  runUSR.hasPrefix("s:6SQLKit"),
                  runUSR.contains("SQLQueryBuilder") || runUSR.contains("SQLQueryFetcher"),
                  let name = run["key.name"] as? String, Self.executionMethods.contains(name) else { continue }
            var base = terminal.base
            if let reference = base.as(DeclReferenceExprSyntax.self),
               let usr = info(reference.baseName.positionAfterSkippingLeadingTrivia)?["key.usr"] as? String,
               let value = bindings[usr] {
                base = value
            }
            guard let raw = base.as(FunctionCallExprSyntax.self),
                  let member = raw.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "raw" else { continue }
            executed.insert(member.declName.baseName.positionAfterSkippingLeadingTrivia)
        }
        var results: [Classification] = []
        for sink in visitor.sinks {
            guard executed.contains(sink.position), let method = info(sink.position),
                  let usr = method["key.usr"] as? String,
                  sinkUSRs.contains(usr), usr.hasPrefix("s:6SQLKit"), usr.contains("SQLDatabase"),
                  method["key.name"] as? String == "raw(_:)" else { continue }
            guard let trace = source(sink.argument, visited: []) else { continue }
            switch trace {
            case .external:
                results.append(Classification(sink: sink.position, assembly: nil))
            case let .assembly(position):
                results.append(Classification(sink: sink.position, assembly: position))
            }
        }
        return results
    }
}

private final class SQLKitFlowVisitor: SyntaxVisitor {
    private(set) var bindings: [(position: AbsolutePosition, expression: ExprSyntax)] = []
    private(set) var sinks: [(position: AbsolutePosition, argument: ExprSyntax)] = []
    private(set) var terminals: [(position: AbsolutePosition, base: ExprSyntax)] = []

    init() { super.init(viewMode: .sourceAccurate) }

    override func visitPost(_ node: VariableDeclSyntax) {
        guard node.bindingSpecifier.tokenKind == .keyword(.let), !node.hasError else { return }
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let value = binding.initializer?.value else { continue }
            bindings.append((name.positionAfterSkippingLeadingTrivia, value))
        }
    }

    private func isUnconditionalFunctionBody(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let ancestor = current {
            if let item = ancestor.as(CodeBlockItemSyntax.self),
               let list = item.parent?.as(CodeBlockItemListSyntax.self),
               list.prefix(while: { $0.position < item.position })
                   .contains(where: definitelyExits) {
                return false
            }
            if ancestor.is(FunctionDeclSyntax.self) {
                var outer = ancestor.parent
                while let parent = outer {
                    if parent.is(FunctionDeclSyntax.self) || parent.is(ClosureExprSyntax.self) {
                        return false
                    }
                    outer = parent.parent
                }
                return true
            }
            if ancestor.is(ClosureExprSyntax.self) || ancestor.is(IfExprSyntax.self) ||
                ancestor.is(SwitchExprSyntax.self) || ancestor.is(GuardStmtSyntax.self) ||
                ancestor.is(WhileStmtSyntax.self) || ancestor.is(ForStmtSyntax.self) ||
                ancestor.is(RepeatStmtSyntax.self) || ancestor.is(DoStmtSyntax.self) ||
                ancestor.is(IfConfigDeclSyntax.self) {
                return false
            }
            current = ancestor.parent
        }
        return false
    }

    private func isDirectExecution(_ node: FunctionCallExprSyntax) -> Bool {
        var current = node.parent
        while let ancestor = current {
            if let item = ancestor.as(CodeBlockItemSyntax.self) {
                if let variable = item.item.as(VariableDeclSyntax.self),
                   variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
                   let binding = variable.bindings.onlyElement,
                   binding.pattern.is(IdentifierPatternSyntax.self), binding.accessorBlock == nil,
                   let value = binding.initializer?.value {
                    return directlyExecutes(value, call: node)
                }
                let expression = item.item.as(ReturnStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
                guard let expression else { return false }
                return directlyExecutes(expression, call: node)
            }
            current = ancestor.parent
        }
        return false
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

    private func definitelyExits(_ item: CodeBlockItemSyntax) -> Bool {
        if item.item.is(ReturnStmtSyntax.self) || item.item.is(ThrowStmtSyntax.self) {
            return true
        }
        if let guardStatement = item.item.as(GuardStmtSyntax.self),
           let condition = guardStatement.conditions.onlyElement?.condition.as(BooleanLiteralExprSyntax.self),
           condition.literal.tokenKind == .keyword(.false),
           let first = guardStatement.body.statements.first {
            return first.item.is(ReturnStmtSyntax.self) || first.item.is(ThrowStmtSyntax.self)
        }
        guard let expression = item.item.as(ExpressionStmtSyntax.self),
              let branch = expression.expression.as(IfExprSyntax.self),
              let condition = branch.conditions.onlyElement?.condition.as(BooleanLiteralExprSyntax.self),
              condition.literal.tokenKind == .keyword(.true),
              let first = branch.body.statements.first else { return false }
        return first.item.is(ReturnStmtSyntax.self) || first.item.is(ThrowStmtSyntax.self)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, let member = node.calledExpression.as(MemberAccessExprSyntax.self) else { return }
        if ["run", "all", "first"].contains(member.declName.baseName.text), let base = member.base,
           isUnconditionalFunctionBody(node), isDirectExecution(node) {
            terminals.append((member.declName.baseName.positionAfterSkippingLeadingTrivia, base))
        }
        guard member.declName.baseName.text == "raw", let argument = node.arguments.first,
              argument.label == nil else { return }
        sinks.append((member.declName.baseName.positionAfterSkippingLeadingTrivia, argument.expression))
    }
}
