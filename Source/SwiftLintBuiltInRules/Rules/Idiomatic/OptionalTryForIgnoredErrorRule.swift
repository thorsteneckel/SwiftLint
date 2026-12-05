import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct OptionalTryForIgnoredErrorRule: AnalyzerRule {
    var configuration = OptionalTryForIgnoredErrorConfiguration()

    static let description = RuleDescription(
        identifier: "optional_try_for_ignored_error",
        name: "Optional Try for Ignored Error",
        description: "Consider `_ = try?` for a single call whose errors the catch explicitly intends to discard",
        rationale: """
            A bare catch with a project-approved intent comment can be shortened when one synchronous
            Void call throws only a known payload-free error domain. Keep the comment with the optional try.
            Selective catches, cleanup, result handling, possible cancellation and unchecked throwing
            arguments need their original control flow. This rule makes a review suggestion without editing.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f() throws {}; func g() { do { try f() } catch { /* intentionally ignored */ } }",
            "enum Failure: Error { case expected }; func f() throws(Failure) {}; func g() { do { try f() } catch {} }",
        ]),
        triggeringExamples: #examples([
            """
            enum CacheMiss: Error { case absent }
            func refresh() throws(CacheMiss) {}
            func check() { ↓do { try refresh() } catch { /* best effort */ } }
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
        var inputs = Inputs(file: file, path: path, arguments: compilerArguments)
        let markers = Set(configuration.intentComments.map { $0.lowercased() })
        return visitor.sites.compactMap { site in
            guard markers.contains(site.comment),
                  site.inputsAreOrdinary(in: file, path: path, arguments: compilerArguments),
                  inputs.hasDiscardableError(site.callee, at: path) else { return nil }
            let location = Location(file: file, position: site.keyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension OptionalTryForIgnoredErrorRule {
    struct Site {
        let keyword: TokenSyntax
        let callee: TokenSyntax
        let comment: String
        let reads: [TokenSyntax]

        init?(_ node: DoStmtSyntax) {
            guard let clause = node.catchClauses.onlyElement, clause.catchItems.isEmpty, clause.body.statements.isEmpty,
                  let intent = Self.intent(in: clause.body),
                  let expression = node.body.statements.onlyElement?.item.as(TryExprSyntax.self),
                  expression.questionOrExclamationMark == nil,
                  let call = expression.expression.as(FunctionCallExprSyntax.self),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            var reads = [TokenSyntax]()
            if let ref = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                callee = ref.baseName
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      let base = member.base?.as(DeclReferenceExprSyntax.self) {
                callee = member.declName.baseName
                reads.append(base.baseName)
            } else {
                return nil
            }
            for argument in call.arguments {
                let value = argument.expression
                if let ref = value.as(DeclReferenceExprSyntax.self) {
                    reads.append(ref.baseName)
                } else if !(value.is(IntegerLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) ||
                    value.is(NilLiteralExprSyntax.self)) {
                    return nil
                }
            }
            keyword = node.doKeyword
            comment = intent
            self.reads = reads
        }

        func inputsAreOrdinary(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            reads.allSatisfy { $0.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments) }
        }

        private static func intent(in body: CodeBlockSyntax) -> String? {
            let pieces = body.leftBrace.trailingTrivia + body.rightBrace.leadingTrivia
            let comments = pieces.compactMap { piece -> String? in
                switch piece {
                case let .lineComment(text): String(text.dropFirst(2))
                case let .blockComment(text): String(text.dropFirst(2).dropLast(2))
                default: nil
                }
            }
            return comments.onlyElement?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    struct Inputs {
        let arguments: [String]
        private let sourcePaths: Set<String>
        private var files: [String: SwiftLintFile]

        init(file: SwiftLintFile, path: URL, arguments: [String]) {
            self.arguments = arguments
            sourcePaths = Set(arguments.filter { $0.hasSuffix(".swift") }).union([path.filepath])
            files = [path.filepath: file]
        }

        mutating func hasDiscardableError(_ callee: TokenSyntax, at path: URL) -> Bool {
            guard let target = declaration(of: callee, at: path),
                  let function = target.token.parent?.as(FunctionDeclSyntax.self), function.name.id == target.token.id,
                  let effects = function.signature.effectSpecifiers, effects.asyncSpecifier == nil,
                  let type = effects.throwsClause?.type, let name = type.as(IdentifierTypeSyntax.self)?.name ??
                    type.as(MemberTypeSyntax.self)?.name, returnsVoid(function, at: target.path),
                  let resolved = declaration(of: name, at: target.path),
                  let domain = resolved.token.parent?.as(EnumDeclSyntax.self), domain.name.id == resolved.token.id,
                  !Self.suggestsCancellation(domain.name.text), domain.attributes.isEmpty else { return false }
            var cases = [EnumCaseElementSyntax]()
            for member in domain.memberBlock.members {
                guard !member.decl.is(IfConfigDeclSyntax.self) else { return false }
                if let group = member.decl.as(EnumCaseDeclSyntax.self) {
                    cases.append(contentsOf: group.elements)
                }
            }
            return !cases.isEmpty && cases.allSatisfy {
                $0.parameterClause == nil && !Self.suggestsCancellation($0.name.text)
            }
        }

        private func returnsVoid(_ function: FunctionDeclSyntax, at path: URL) -> Bool {
            guard let output = function.signature.returnClause?.type else { return true }
            if output.as(TupleTypeSyntax.self)?.elements.isEmpty == true {
                return true
            }
            guard let name = output.as(IdentifierTypeSyntax.self)?.name ?? output.as(MemberTypeSyntax.self)?.name
            else { return false }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? request.sendIfNotDisabled())?["key.typeusr"] as? String == "$sytmD"
        }

        private static func suggestsCancellation(_ name: String) -> Bool {
            let lowercase = name.lowercased()
            return ["cancel", "abort", "interrupt"].contains(where: lowercase.contains)
        }

        private mutating func declaration(of name: TokenSyntax, at path: URL) -> (token: TokenSyntax, path: URL)? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), let source = info["key.filepath"] as? String,
                  sourcePaths.contains(where: { URL(fileURLWithPath: $0).matchesSourceKitFilePath(source) }),
                  let offset = info["key.offset"] as? Int64 else { return nil }
            let target = URL(fileURLWithPath: source)
            if files[source] == nil {
                files[source] = SwiftLintFile(path: target)
            }
            guard let token = files[source]?.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset)))
            else { return nil }
            return (token, target)
        }
    }

    final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: DoStmtSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}
