import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SerialIndependentJobsRule: AnalyzerRule {
    var configuration = SerialIndependentJobsConfiguration()

    private static let exampleConfig = ["independent_batches": ["main.sendAll(_:)": ["main.send(_:)": 3]]]

    static let description = RuleDescription(
        identifier: "serial_independent_jobs",
        name: "Serial Independent Jobs",
        description: "Consider bounded concurrency for independent operations in a throughput-sensitive batch",
        rationale: """
            Configure `independent_batches` only for a measured throughput requirement where the jobs
            may run independently and finish out of order. Under the batch function's declaration path,
            map each job function to its maximum number of concurrent operations. A compiler USR can
            identify an individual overload. A path applies to all overloads with that path.

            The rule checks a plain loop over a Swift Array whose only statement awaits the configured
            operation on the current element. Keep serial execution when order or prior results matter.
            Account for rate limits, cancellation and error propagation before scheduling more work.
            """,
        kind: .performance,
        nonTriggeringExamples: [
            """
            func send(_ item: Int) async {}
            func sendAll(_ items: [Int]) async {
                for item in items { await send(item); print(item) }
            }
            """.asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            """
            func send(_ item: Int) async {}
            func sendAll(_ items: [Int]) async {
                ↓for item in items { await send(item) }
            }
            """.asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let limits = configuration.independentBatches.limits
        guard let path = file.path, limits.isNotEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let elementType = types[candidate.element],
                  types[candidate.loop.sequence] == "Swift.Array<\(elementType)>",
                  let batch = ResolvedSymbolPath(at: candidate.batch, in: path, compilerArguments: compilerArguments),
                  let jobs = limits[batch.preciseIdentifier] ?? limits[batch.components.joined(separator: ".")],
                  let job = ResolvedSymbolPath(at: candidate.operation, in: path, compilerArguments: compilerArguments),
                  let limit = jobs[job.preciseIdentifier] ?? jobs[job.components.joined(separator: ".")],
                  isAsync(job) else { return nil }
            let location = Location(file: file, position: candidate.loop.forKeyword.positionAfterSkippingLeadingTrivia)
            let reason = "Consider running up to \(limit) independent `\(candidate.operation.text)` jobs concurrently"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private func isAsync(_ symbol: ResolvedSymbolPath) -> Bool {
        guard let text = symbol.declarationText else { return false }
        let tree = Parser.parse(source: "struct Container {\n" + text + "\n}")
        let declaration = tree.statements.first?.item.as(StructDeclSyntax.self)?.memberBlock.members.first?.decl
        return declaration?.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.asyncSpecifier != nil
    }

    private struct Candidate {
        let loop: ForStmtSyntax
        let batch: TokenSyntax
        let operation: TokenSyntax
        let element: DeclReferenceExprSyntax

        init?(_ loop: ForStmtSyntax) {
            guard loop.tryKeyword == nil, loop.awaitKeyword == nil, loop.caseKeyword == nil, loop.whereClause == nil,
                  let binding = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let body = loop.parent?.parent?.parent?.as(CodeBlockSyntax.self),
                  let function = body.parent?.as(FunctionDeclSyntax.self),
                  let expression = loop.body.statements.onlyElement?.item.as(ExprSyntax.self) else { return nil }
            let attempt = expression.as(TryExprSyntax.self)
            guard attempt?.questionOrExclamationMark == nil,
                  let awaited = (attempt?.expression ?? expression).as(AwaitExprSyntax.self),
                  let call = awaited.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self),
                  argument.baseName.text == binding.text, let callee = Self.callee(call) else { return nil }
            self.loop = loop
            batch = function.name
            operation = callee
            element = argument
        }

        private static func callee(_ call: FunctionCallExprSyntax) -> TokenSyntax? {
            if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                return reference.baseName
            }
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
            else { return nil }
            return member.declName.baseName
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: ForStmtSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
