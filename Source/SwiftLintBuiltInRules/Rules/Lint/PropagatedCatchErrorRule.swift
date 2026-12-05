import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PropagatedCatchErrorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "propagated_catch_error",
        name: "Propagated Catch Error",
        description: "Let the final catch propagate the original error after the earlier handlers",
        rationale: """
            A final unfiltered handler can add a name to an error and immediately throw it again.
            Removing that handler leaves earlier selective catches in place. The compiler must resolve
            the thrown reference to this catch binding and accept the remaining source with the same
            compiler arguments. The analyzer checks explicit untyped throwing scopes and preserves comments,
            filters, typed throws and handlers that perform additional work. The syntax-only `bare_catch_rethrow`
            rule covers a single implicit catch.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            enum Fault: Error { case absent }
            func work(_ body: () throws -> Void) throws {
                do { try body() } catch Fault.absent {} catch { throw Fault.absent }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            enum Fault: Error { case absent }
            func work(_ body: () throws -> Void) throws {
                do { try body() } catch Fault.absent {} ↓catch { throw error }
            }
            """,
            """
            func work(_ body: () throws -> Void) throws {
                do { try body() } ↓catch let failure { throw failure }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.candidates.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.candidates.compactMap { candidate in
            guard candidate.rethrowsBinding(path: path, arguments: compilerArguments) else { return nil }
            let clause = candidate.clause
            var bytes = Array(file.contents.utf8)
            let start = clause.positionAfterSkippingLeadingTrivia.utf8Offset
            bytes.removeSubrange(start..<clause.endPositionBeforeTrailingTrivia.utf8Offset)
            guard let source = String(bytes: bytes, encoding: .utf8),
                  path.withTypeCheckedBuffer(contents: source, compilerArguments: compilerArguments,
                                             check: { _, _ in true })
            else { return nil }
            let location = Location(file: file, position: clause.catchKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private struct Candidate {
        let clause: CatchClauseSyntax
        let reference: TokenSyntax
        let binding: TokenSyntax

        func rethrowsBinding(path: URL, arguments: [String]) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(reference.positionAfterSkippingLeadingTrivia),
                arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled() else { return false }
            return path.matchesSourceKitFilePath(info["key.filepath"] as? String) &&
                info["key.offset"] as? Int64 == Int64(binding.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: DoStmtSyntax) {
            guard !node.hasError, node.throwsClause == nil, let clause = node.catchClauses.last,
                  !clause.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }), let item = clause.body.statements.onlyElement?.item.as(ThrowStmtSyntax.self),
                  let reference = item.expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
                  hasUntypedThrowingScope(node) else { return }
            let binding: TokenSyntax
            if clause.catchItems.isEmpty {
                guard node.catchClauses.count > 1, reference.baseName.text == "error" else { return }
                binding = clause.body.leftBrace
            } else {
                guard let item = clause.catchItems.onlyElement, item.whereClause == nil,
                      let pattern = item.pattern?.as(ValueBindingPatternSyntax.self),
                      let name = pattern.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      name.identifier == reference.baseName.identifier else { return }
                binding = name
            }
            candidates.append(Candidate(clause: clause, reference: reference.baseName, binding: binding))
        }

        private func hasUntypedThrowingScope(_ node: DoStmtSyntax) -> Bool {
            var parent = node.parent
            while let current = parent {
                if let closure = current.as(ClosureExprSyntax.self) {
                    return isUntyped(closure.signature?.effectSpecifiers?.throwsClause)
                }
                if let function = current.as(FunctionDeclSyntax.self) {
                    return isUntyped(function.signature.effectSpecifiers?.throwsClause)
                }
                if let initializer = current.as(InitializerDeclSyntax.self) {
                    return isUntyped(initializer.signature.effectSpecifiers?.throwsClause)
                }
                if let accessor = current.as(AccessorDeclSyntax.self) {
                    return isUntyped(accessor.effectSpecifiers?.throwsClause)
                }
                if current.as(DoStmtSyntax.self)?.throwsClause != nil {
                    return false
                }
                parent = current.parent
            }
            return false
        }

        private func isUntyped(_ clause: ThrowsClauseSyntax?) -> Bool {
            clause != nil && clause?.type == nil
        }
    }
}
