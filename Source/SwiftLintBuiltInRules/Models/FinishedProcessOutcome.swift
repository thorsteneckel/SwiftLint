import Foundation
import SwiftLintCore
import SwiftSyntax

/// A newly created Process whose completed operation promises a success or termination outcome.
struct FinishedProcessOutcome {
    enum Outcome {
        case flag(ExprSyntax), status(ExprSyntax), success(FunctionCallExprSyntax), checkedVoid
    }

    let body: CodeBlockSyntax
    let wait: MemberAccessExprSyntax
    let run: MemberAccessExprSyntax
    let receiver: TokenSyntax
    let outcome: Outcome
    let ignoresLaunchError: Bool

    init?(_ function: FunctionDeclSyntax) {
        guard let body = function.body else { return nil }
        let items = Array(body.statements)
        let name = function.name.text.lowercased()
        let outcome: Outcome
        let waitIndex: Int
        if let result = items.last?.item.as(ReturnStmtSyntax.self)?.expression {
            guard let match = Self.outcome(result, name: name) else { return nil }
            outcome = match
            waitIndex = items.count - 2
        } else {
            guard ["runchecked", "executechecked", "requirecommandsuccess", "checkexitstatus"].contains(name),
                  function.signature.effectSpecifiers?.throwsClause != nil,
                  function.signature.returnClause == nil else { return nil }
            outcome = .checkedVoid
            waitIndex = items.count - 1
        }
        guard waitIndex > 0, let call = items[waitIndex].item.as(FunctionCallExprSyntax.self),
              let wait = Self.method(call, named: "waitUntilExit"),
              let receiver = wait.base?.as(DeclReferenceExprSyntax.self)?.baseName,
              let launch = Self.launch(in: items[waitIndex - 1]),
              launch.member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == receiver.text
        else { return nil }
        self.body = body
        self.outcome = outcome
        self.wait = wait
        run = launch.member
        self.receiver = receiver
        ignoresLaunchError = launch.ignoresError
    }

    private static func outcome(_ result: ExprSyntax, name: String) -> Outcome? {
        if result.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
           ["terminationstatus", "exitstatus", "exitcode"].contains(where: name.hasSuffix) {
            return .status(result)
        }
        guard !["launch", "spawn", "start"].contains(where: name.contains),
              ["succeeded", "successful", "successfully", "succeeds", "checked"].contains(where: name.hasSuffix)
        else { return nil }
        if result.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" {
            return .flag(result)
        }
        guard let call = result.as(FunctionCallExprSyntax.self), let arg = call.arguments.onlyElement,
              arg.label == nil, arg.expression.as(TupleExprSyntax.self)?.elements.isEmpty == true,
              call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "success"
        else { return nil }
        return .success(call)
    }

    private static func launch(in item: CodeBlockItemSyntax) -> (member: MemberAccessExprSyntax, ignoresError: Bool)? {
        let start: CodeBlockItemSyntax
        var fallsThrough = false
        if let block = item.item.as(DoStmtSyntax.self) {
            guard !block.catchClauses.isEmpty, let only = block.body.statements.onlyElement else { return nil }
            start = only
            fallsThrough = block.catchClauses.contains { clause in
                guard let last = clause.body.statements.last else { return true }
                return !last.item.is(ThrowStmtSyntax.self) && !last.item.is(ReturnStmtSyntax.self)
            }
        } else {
            start = item
        }
        let expr: ExprSyntax?
        if let ignored = start.item.as(InfixOperatorExprSyntax.self),
           ignored.leftOperand.is(DiscardAssignmentExprSyntax.self),
           ignored.operator.is(AssignmentExprSyntax.self) {
            expr = ignored.rightOperand
        } else {
            expr = start.item.as(ExprSyntax.self)
        }
        guard let attempt = expr?.as(TryExprSyntax.self),
              let call = attempt.expression.as(FunctionCallExprSyntax.self), let member = method(call, named: "run")
        else { return nil }
        return (member, fallsThrough || attempt.questionOrExclamationMark != nil)
    }

    private static func method(_ call: FunctionCallExprSyntax, named: String) -> MemberAccessExprSyntax? {
        guard !call.hasError, call.arguments.isEmpty, call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == named
        else { return nil }
        return member
    }

    func matches(
        constants: FileLocalConstants, types: SourceKitExpressionTypes, path: URL, arguments: [String]
    ) -> Bool {
        guard let base = wait.base, let runBase = run.base?.as(DeclReferenceExprSyntax.self),
              types[base] == "Foundation.Process", types[runBase] == "Foundation.Process",
              let declaration = constants.initializer(for: receiver, in: path, arguments: arguments),
              let owner = constants.initializer(for: runBase.baseName, in: path, arguments: arguments),
              declaration.offset == owner.offset,
              body.positionAfterSkippingLeadingTrivia.utf8Offset < owner.offset,
              owner.offset < run.positionAfterSkippingLeadingTrivia.utf8Offset,
              let creation = owner.expression.as(FunctionCallExprSyntax.self), creation.arguments.isEmpty,
              creation.trailingClosure == nil,
              let type = creation.calledExpression.lastToken(viewMode: .sourceAccurate),
              types[creation] == "Foundation.Process",
              Self.process(type, "Process", in: path, arguments: arguments),
              Self.process(run.declName.baseName, "run()", in: path, arguments: arguments),
              Self.process(wait.declName.baseName, "waitUntilExit()", in: path, arguments: arguments),
              hasOnlySetupUses(declaration: declaration.offset, runBase: runBase, path: path, arguments: arguments)
        else { return false }
        switch outcome {
        case let .flag(expr):
            return types[expr] == "Swift.Bool"
        case let .status(expr):
            return ["Swift.Int", "Swift.Int32"].contains(types[expr])
        case let .success(call):
            guard types[call]?.hasPrefix("Swift.Result<(), ") == true,
                  let name = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
            else { return false }
            return name.refersToStandardLibrarySymbol(named: "success(_:)", in: path, compilerArguments: arguments)
        case .checkedVoid:
            return true
        }
    }

    private func hasOnlySetupUses(
        declaration: Int, runBase: DeclReferenceExprSyntax, path: URL, arguments: [String]
    ) -> Bool {
        let allowed = [
            declaration,
            runBase.baseName.positionAfterSkippingLeadingTrivia.utf8Offset,
            receiver.positionAfterSkippingLeadingTrivia.utf8Offset,
        ]
        let setup = [
            "executableURL",
            "arguments",
            "environment",
            "currentDirectoryURL",
            "standardInput",
            "standardOutput",
            "standardError",
            "qualityOfService",
            "launchPath",
        ]
        return body.tokens(viewMode: .sourceAccurate).allSatisfy { token in
            guard token.tokenKind == receiver.tokenKind,
                  !allowed.contains(token.positionAfterSkippingLeadingTrivia.utf8Offset) else { return true }
            guard let ref = token.parent?.as(DeclReferenceExprSyntax.self),
                  let member = ref.parent?.as(MemberAccessExprSyntax.self), member.base?.id == ref.id,
                  let assignment = member.parent?.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self), assignment.leftOperand.id == member.id,
                  member.position < run.position, setup.contains(member.declName.baseName.text) else { return false }
            let name = member.declName.baseName
            return Self.process(name, name.text, in: path, arguments: arguments)
        }
    }

    private static func process(_ token: TokenSyntax, _ name: String, in file: URL, arguments: [String]) -> Bool {
        token.refersToSystemSymbol(
            named: name, inModules: ["Foundation.NSTask"], in: file, compilerArguments: arguments
        )
    }
}
