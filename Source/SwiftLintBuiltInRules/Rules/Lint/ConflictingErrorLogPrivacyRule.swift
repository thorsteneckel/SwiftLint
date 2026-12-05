import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ConflictingErrorLogPrivacyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "conflicting_error_log_privacy",
        name: "Conflicting Error Log Privacy",
        description: "Remove or redact this public copy of the caught error description marked private in the same log",
        rationale: """
            The unified logging system applies privacy to each interpolated field independently. Publishing an
            identical copy of a redacted error description in the same entry exposes the value. This analyzer
            resolves the caught error, its immutable description and the actual OSLog string interpolations in
            an error or fault message. Separate public error codes can still provide diagnostic context.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"""
            import Foundation
            import OSLog
            func recover(_ logger: Logger, _ work: () throws -> Void) {
                do { try work() } catch {
                    let detail = error.localizedDescription
                    logger.error("Cause: \(detail, privacy: .private)")
                }
            }
            """#.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            #"""
            import Foundation
            import OSLog
            func recover(_ logger: Logger, _ work: () throws -> Void) {
                do { try work() } catch {
                    let detail = error.localizedDescription
                    logger.error("Cause: \(detail, privacy: .private); detail: \(detail, privacy: .↓public)")
                }
            }
            """#.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard finder.logs.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return finder.logs.flatMap { entry in
            entry.disclosures(path: path, arguments: compilerArguments).map { token in
                let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var logs = [CaughtErrorLog]()

        override func visitPost(_ node: CatchClauseSyntax) {
            if let entry = CaughtErrorLog(node) {
                logs.append(entry)
            }
        }
    }
}

private struct CaughtErrorLog {
    let source: TokenSyntax
    let errorPosition: AbsolutePosition
    let property: TokenSyntax
    let description: TokenSyntax
    let loggerMethod: TokenSyntax
    let fields: [LogPrivacyField]

    init?(_ clause: CatchClauseSyntax) {
        let items = clause.body.statements
        let hasFallback = items.last?.item.as(ReturnStmtSyntax.self)?.isLogFallback == true
        guard items.count == 2 || (items.count == 3 && hasFallback),
              let variable = items.first?.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "let",
              let binding = variable.bindings.onlyElement, let name = binding.pattern.as(IdentifierPatternSyntax.self),
              let access = binding.initializer?.value.as(MemberAccessExprSyntax.self),
              access.declName.baseName.text == "localizedDescription",
              let caught = access.base?.as(DeclReferenceExprSyntax.self),
              let errorPosition = clause.loggedErrorPosition(named: caught.baseName.text),
              let call = items.dropFirst().first?.item.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["error", "fault"].contains(member.declName.baseName.text), let arg = call.arguments.onlyElement,
              arg.label == nil, let message = arg.expression.as(StringLiteralExprSyntax.self) else { return nil }
        let fields = message.segments.compactMap { segment in
            segment.as(ExpressionSegmentSyntax.self).flatMap { LogPrivacyField($0, binding: name.identifier.text) }
        }
        guard fields.contains(where: \.isPublic), fields.contains(where: { !$0.isPublic }) else { return nil }
        source = caught.baseName
        self.errorPosition = errorPosition
        property = access.declName.baseName
        description = name.identifier
        loggerMethod = member.declName.baseName
        self.fields = fields
    }

    func disclosures(path: URL, arguments: [String]) -> [TokenSyntax] {
        guard source.isLogBinding(at: errorPosition, path: path, arguments: arguments),
              property.refersToSystemSymbol(named: "localizedDescription", inModules: ["Foundation"],
                                            in: path, compilerArguments: arguments),
              loggerMethod.refersToSystemSymbol(named: loggerMethod.text + "(_:)", inModules: ["os"],
                                                in: path, compilerArguments: arguments) else { return [] }
        let valid = fields.filter { $0.isSDKField(of: description, path: path, arguments: arguments) }
        guard valid.contains(where: { !$0.isPublic }) else { return [] }
        return valid.filter(\.isPublic).map(\.privacy)
    }
}

private struct LogPrivacyField {
    let binding: TokenSyntax
    let interpolation: TokenSyntax
    let privacy: TokenSyntax
    let privacyName: String
    var isPublic: Bool { privacyName == "public" }

    init?(_ segment: ExpressionSegmentSyntax, binding name: String) {
        guard segment.expressions.count == 2, let value = segment.expressions.first, value.label == nil,
              let ref = value.expression.as(DeclReferenceExprSyntax.self), ref.baseName.text == name,
              let policy = segment.expressions.last, policy.label?.text == "privacy" else { return nil }
        let member: MemberAccessExprSyntax
        if let simple = policy.expression.as(MemberAccessExprSyntax.self),
           ["private", "sensitive", "public"].contains(simple.declName.baseName.text) {
            member = simple
            privacyName = simple.declName.baseName.text
        } else {
            guard let call = policy.expression.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
                  call.arguments.first?.label?.text == "mask",
                  let masked = call.calledExpression.as(MemberAccessExprSyntax.self),
                  ["private", "sensitive"].contains(masked.declName.baseName.text) else { return nil }
            member = masked
            privacyName = masked.declName.baseName.text + "(mask:)"
        }
        binding = ref.baseName
        interpolation = segment.leftParen
        privacy = member.declName.baseName
    }

    func isSDKField(of declaration: TokenSyntax, path: URL, arguments: [String]) -> Bool {
        binding.isLogBinding(at: declaration.positionAfterSkippingLeadingTrivia, path: path, arguments: arguments) &&
            interpolation.refersToSystemSymbol(named: "appendInterpolation(_:align:privacy:)", inModules: ["os"],
                                               in: path, compilerArguments: arguments) &&
            privacy.refersToSystemSymbol(named: privacyName, inModules: ["os"], in: path, compilerArguments: arguments)
    }
}

private extension ReturnStmtSyntax {
    var isLogFallback: Bool {
        guard let expression else { return true }
        return expression.is(BooleanLiteralExprSyntax.self) || expression.is(NilLiteralExprSyntax.self)
    }
}

private extension CatchClauseSyntax {
    func loggedErrorPosition(named name: String) -> AbsolutePosition? {
        if catchItems.isEmpty, name == "error" {
            return body.leftBrace.positionAfterSkippingLeadingTrivia
        }
        guard let clause = catchItems.onlyElement, clause.whereClause == nil,
              let binding = clause.pattern?.as(ValueBindingPatternSyntax.self), binding.bindingSpecifier.text == "let",
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self), pattern.identifier.text == name
        else { return nil }
        return pattern.identifier.positionAfterSkippingLeadingTrivia
    }
}

private extension TokenSyntax {
    func isLogBinding(at position: AbsolutePosition, path: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64 else { return false }
        return offset == Int64(position.utf8Offset)
    }
}
