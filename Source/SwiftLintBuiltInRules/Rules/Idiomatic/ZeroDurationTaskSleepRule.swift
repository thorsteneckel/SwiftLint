import SwiftLintCore
import SwiftSyntax

struct ZeroDurationTaskSleepRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "zero_duration_task_sleep",
        name: "Zero Duration Task Sleep",
        description: "Consider `Task.yield()` when a zero-duration sleep only serves as a scheduling point",
        rationale: """
            A call to `Task.yield()` expresses an intention to give other work a chance to run. The runtime may
            immediately resume the same task. The analyzer checks discarded `try? await Task.sleep` calls with zero
            nanoseconds or `Duration.zero`, using the standard clock. A throwing sleep can observe cancellation;
            preserve any code that propagates or handles this error or inspects the optional result.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func pause() async throws { try await Task.sleep(nanoseconds: 0) }",
            "func pause() async { try? await Task.sleep(nanoseconds: 10) }",
            "func pause() async -> Void? { try? await Task.sleep(nanoseconds: 0) }",
        ]),
        triggeringExamples: #examples([
            "func pause() async { try? await Task.↓sleep(nanoseconds: 0) }",
            "@available(macOS 13, iOS 16, *) func pause() async { _ = try? await Task.↓sleep(for: .zero) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        return visitor.candidates.compactMap { candidate in
            guard candidate.symbols.allSatisfy({ token, name in
                token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: compilerArguments)
            }) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.position))
        }
    }
}

private extension ZeroDurationTaskSleepRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [(position: AbsolutePosition, symbols: [(TokenSyntax, String)])]()

        override func visitPost(_ node: TryExprSyntax) {
            guard node.questionOrExclamationMark?.text == "?", node.isDiscardedSleepResult,
                  let call = node.expression.as(AwaitExprSyntax.self)?.expression.as(FunctionCallExprSyntax.self),
                  !call.hasError, call.trailingClosure == nil, let argument = call.arguments.onlyElement,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "sleep",
                  let typeName = member.base?.as(DeclReferenceExprSyntax.self)?.baseName, typeName.text == "Task"
            else { return }
            let sleep = member.declName.baseName
            var symbols = [(typeName, "Task")]
            switch argument.label?.text {
            case "nanoseconds":
                guard argument.expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 0
                else { return }
                symbols.append((sleep, "sleep(nanoseconds:)"))
            case "for":
                guard let zero = argument.expression.as(MemberAccessExprSyntax.self),
                      zero.declName.baseName.text == "zero"
                else { return }
                if let base = zero.base {
                    guard let name = base.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "Duration"
                    else { return }
                    symbols.append((name, "Duration"))
                }
                symbols.append((zero.declName.baseName, "zero"))
                symbols.append((sleep, "sleep(for:tolerance:clock:)"))
            default:
                return
            }
            candidates.append((sleep.positionAfterSkippingLeadingTrivia, symbols))
        }
    }
}

private extension TryExprSyntax {
    var isDiscardedSleepResult: Bool {
        if let assignment = parent?.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self),
           assignment.leftOperand.is(DiscardAssignmentExprSyntax.self), assignment.rightOperand.id == id {
            return true
        }
        guard let item = parent?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let body = list.parent?.as(CodeBlockSyntax.self), let function = body.parent?.as(FunctionDeclSyntax.self),
              function.parent?.is(CodeBlockItemSyntax.self) == true, function.signature.returnClause == nil
        else { return false }
        // A result builder can inspect intermediate expressions, even in a function returning Void.
        return function.attributes.allSatisfy {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "available"
        }
    }
}
