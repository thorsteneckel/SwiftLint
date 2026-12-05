import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct ProcessNullDeviceRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "process_null_device",
        name: "Process Null Device",
        description: "Use FileHandle.nullDevice when redirecting a process stream to the null device",
        rationale: """
            Foundation provides a null-device file handle that can be used as Process.standardInput,
            standardOutput, or standardError. Opening /dev/null specifically for a direct assignment
            embeds a platform path. The rule checks immediately assigned Foundation file handles with a
            compatible access mode. Keep a dedicated handle if the program needs to own and close it.
            Stored handles, ordinary file paths, file descriptors and unrelated properties are skipped.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "let proc = Process()\nproc.standardOutput = FileHandle.nullDevice",
            #"let handle = FileHandle(forWritingAtPath: "/dev/null")"#,
            #"let destination = URL(fileURLWithPath: "/dev/null")"#,
            "let proc = Process()\nproc.standardOutput = Pipe()",
            #"logger.standardOutput = FileHandle(forWritingAtPath: "/dev/null")"#,
        ]),
        triggeringExamples: #examples([
            "let proc = Process()\nproc.standardOutput = ↓FileHandle(forWritingAtPath: \"/dev/null\")",
            """
            let proc = Foundation.Process()
            proc.standardInput = ↓Foundation.FileHandle(forReadingAtPath: "/dev/null")
            """,
        ])
    )
}

private extension ProcessNullDeviceRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard let handle = processNullDeviceHandle(in: node) else { return }
            violations.append(handle.positionAfterSkippingLeadingTrivia)
        }
    }
}

private func processNullDeviceHandle(in assignment: InfixOperatorExprSyntax) -> FunctionCallExprSyntax? {
    guard !assignment.hasError, assignment.operator.is(AssignmentExprSyntax.self),
          let property = assignment.leftOperand.as(MemberAccessExprSyntax.self),
          let base = property.base, isProcess(base),
          let call = handleConstructor(assignment.rightOperand),
          ["FileHandle", "FileHandle.init", "Foundation.FileHandle", "Foundation.FileHandle.init"]
              .contains(call.calledExpression.trimmedDescription),
          call.arguments.count == 1, let argument = call.arguments.first,
          let label = argument.label?.text,
          accessMode(label, matches: property.declName.baseName.text),
          let literal = argument.expression.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
          literal.segments.first?.as(StringSegmentSyntax.self)?.content.text == "/dev/null" else { return nil }
    return call
}

private func handleConstructor(_ expression: ExprSyntax) -> FunctionCallExprSyntax? {
    if let forced = expression.as(ForceUnwrapExprSyntax.self) {
        return forced.expression.as(FunctionCallExprSyntax.self)
    }
    return expression.as(FunctionCallExprSyntax.self)
}

private func accessMode(_ label: String, matches property: String) -> Bool {
    switch property {
    case "standardInput": label == "forReadingAtPath" || label == "forUpdatingAtPath"
    case "standardOutput", "standardError": label == "forWritingAtPath" || label == "forUpdatingAtPath"
    default: false
    }
}

private func isProcess(_ expression: ExprSyntax) -> Bool {
    guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.text else { return false }
    var ancestor: Syntax? = Syntax(expression)
    while let node = ancestor {
        if let item = node.as(CodeBlockItemSyntax.self), let siblings = node.parent?.as(CodeBlockItemListSyntax.self) {
            return hasProcessBinding(name, before: item, in: siblings)
        }
        ancestor = node.parent
    }
    return false
}

private func hasProcessBinding(_ name: String, before use: CodeBlockItemSyntax, in siblings: CodeBlockItemListSyntax)
    -> Bool {
    for prior in siblings.prefix(while: { $0.id != use.id }).reversed() {
        if prior.item.is(IfConfigDeclSyntax.self) {
            return false
        }
        if let statement = prior.item.as(GuardStmtSyntax.self),
           statement.conditions.contains(where: {
               $0.condition.as(OptionalBindingConditionSyntax.self)?.pattern.trimmedDescription == name
           }) {
            return false
        }
        if let decl = prior.item.as(VariableDeclSyntax.self),
           let binding = decl.bindings.first(where: { binding in
               binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name
           }) {
            if let type = binding.typeAnnotation?.type {
                return ["Foundation.Process", "Process"].contains(type.trimmedDescription)
            }
            guard let constructor = binding.initializer?.value.as(FunctionCallExprSyntax.self) else { return false }
            return ["Foundation.Process", "Foundation.Process.init", "Process", "Process.init"]
                .contains(constructor.calledExpression.trimmedDescription) && constructor.arguments.isEmpty
        }
    }
    let function = siblings.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self)
    let parameter = function?.signature.parameterClause.parameters.first {
        ($0.secondName ?? $0.firstName).text == name
    }
    return parameter.map { ["Process", "Foundation.Process"].contains($0.type.trimmedDescription) } == true
}
