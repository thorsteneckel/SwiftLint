import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ConflictingErrorLogPrivacyRule: AnalyzerRule {
    var configuration = ConflictingErrorLogPrivacyConfiguration()

    static let description = RuleDescription(
        identifier: "conflicting_error_log_privacy",
        name: "Conflicting Error Log Privacy",
        description: "Remove or redact this public copy of the caught error description marked private in the same log",
        rationale: """
            The unified logging system applies privacy to each interpolated field independently. Publishing an
            identical copy of a redacted error description in the same entry exposes the value. This analyzer
            resolves the caught error, its immutable description and the actual OSLog string interpolations in
            an error or fault message. Separate public error codes can still provide diagnostic context.
            The optional `handled_error_function_usrs` list identifies functions where locally handled errors
            must be included privately in existing error or fault messages. Obtain the exact declaration USR from
            SourceKit cursor information (`key.usr`) at the function name using the target's compiler arguments.
            Only unconditional catches containing a direct error or fault log, optionally preceded by an immutable
            localizedDescription alias and followed by a literal return, are checked. Other handler shapes, implicit
            privacy and complex interpolations are outside this contract. No log is required for an unlogged catch.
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
        let finder = Visitor(checkHandled: configuration.handledErrorFunctionUSRs.isNotEmpty)
        finder.walk(file.syntaxTree)
        guard finder.logs.isNotEmpty || finder.handledLogs.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        var conflictClauses = Set<SyntaxIdentifier>()
        let existing = finder.logs.flatMap { entry in
            let tokens = entry.disclosures(path: path, arguments: compilerArguments)
            if tokens.isNotEmpty {
                conflictClauses.insert(entry.clauseID)
            }
            return tokens.map { token in
                let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
        guard configuration.handledErrorFunctionUSRs.isNotEmpty else { return existing }
        let selected = finder.handledLogs.compactMap { entry -> StyleViolation? in
            guard !conflictClauses.contains(entry.clause.id),
                  let result = entry.violation(
                      functionUSRs: configuration.handledErrorFunctionUSRs, path: path, arguments: compilerArguments
                  ) else { return nil }
            let location = Location(file: file, position: result.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: result.reason)
        }
        return existing + selected
    }

    private final class Visitor: SyntaxVisitor {
        var logs = [CaughtErrorLog]()
        var handledLogs = [HandledErrorLog]()
        let checkHandled: Bool

        init(checkHandled: Bool) {
            self.checkHandled = checkHandled
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: CatchClauseSyntax) {
            if let entry = CaughtErrorLog(node) {
                logs.append(entry)
            }
            if checkHandled, let entry = HandledErrorLog(node) {
                handledLogs.append(entry)
            }
        }
    }
}

private struct HandledErrorLog {
    let function: TokenSyntax
    let clause: CatchClauseSyntax
    let loggerMethod: TokenSyntax
    let message: StringLiteralExprSyntax
    let alias: (name: TokenSyntax, source: TokenSyntax, property: TokenSyntax)?

    init?(_ clause: CatchClauseSyntax) {
        var parent = clause.parent
        var function: FunctionDeclSyntax?
        while let node = parent {
            if let declaration = node.as(FunctionDeclSyntax.self) {
                function = declaration
                break
            }
            if node.is(ClosureExprSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(AccessorDeclSyntax.self) ||
                node.isProtocol((any DeclGroupSyntax).self) {
                return nil
            }
            parent = node.parent
        }
        guard let function, clause.isUnconditionalCatch else { return nil }
        var statements = Array(clause.body.statements)
        if statements.last?.item.as(ReturnStmtSyntax.self)?.isLogFallback == true {
            statements.removeLast()
        }
        guard (1...2).contains(statements.count),
              let call = statements.last?.item.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["error", "fault"].contains(member.declName.baseName.text),
              let argument = call.arguments.onlyElement, argument.label == nil,
              let message = argument.expression.as(StringLiteralExprSyntax.self) else { return nil }
        if statements.count == 2 {
            guard let variable = statements[0].item.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
                  let binding = variable.bindings.onlyElement, binding.typeAnnotation == nil,
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  let property = binding.initializer?.value.as(MemberAccessExprSyntax.self),
                  property.declName.baseName.text == "localizedDescription",
                  let source = property.base?.as(DeclReferenceExprSyntax.self) else { return nil }
            alias = (pattern.identifier, source.baseName, property.declName.baseName)
        } else {
            alias = nil
        }
        self.function = function.name
        self.clause = clause
        self.loggerMethod = member.declName.baseName
        self.message = message
    }

    func violation(functionUSRs: Set<String>, path: URL, arguments: [String]) -> (token: TokenSyntax, reason: String)? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(function.positionAfterSkippingLeadingTrivia.utf8Offset),
            arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let usr = info["key.usr"] as? String,
              functionUSRs.contains(usr),
              loggerMethod.refersToSystemSymbol(named: loggerMethod.text + "(_:)", inModules: ["os"],
                                                in: path, compilerArguments: arguments) else { return nil }
        if let alias {
            guard let position = clause.loggedErrorPosition(named: alias.source.text),
                  alias.source.isLogBinding(at: position, path: path, arguments: arguments),
                  alias.property.refersToSystemSymbol(named: "localizedDescription", inModules: ["Foundation"],
                                                      in: path, compilerArguments: arguments) else { return nil }
        }
        return fieldViolation(path: path, arguments: arguments)
    }

    private enum FieldResult {
        case unknown, unrelated, privateError, publicError(TokenSyntax)
    }

    private func fieldViolation(path: URL, arguments: [String]) -> (token: TokenSyntax, reason: String)? {
        var foundPrivate = false
        var unknownField = false
        var publicField: TokenSyntax?
        for segment in message.segments {
            guard let expression = segment.as(ExpressionSegmentSyntax.self) else { continue }
            switch classify(expression, path: path, arguments: arguments) {
            case .unknown: unknownField = true
            case .unrelated: continue
            case .privateError: foundPrivate = true
            case let .publicError(token): publicField = token
            }
        }
        if let publicField {
            return (publicField, "Log the caught error description privately instead of exposing it publicly")
        }
        guard !foundPrivate, !unknownField else { return nil }
        return (loggerMethod, "Include the caught error privately in this log message")
    }

    private func classify(_ expression: ExpressionSegmentSyntax, path: URL, arguments: [String]) -> FieldResult {
        guard let value = expression.expressions.first, value.label == nil else { return .unknown }
        let reference = value.expression.as(DeclReferenceExprSyntax.self)
        let access = value.expression.as(MemberAccessExprSyntax.self)
        let source = reference?.baseName ?? access?.base?.as(DeclReferenceExprSyntax.self)?.baseName
        guard let source else {
            let isLiteral = value.expression.is(IntegerLiteralExprSyntax.self) ||
                value.expression.is(BooleanLiteralExprSyntax.self)
            return isLiteral ? .unrelated : .unknown
        }
        let matchesAlias = alias.map { source.text == $0.name.text } == true
        let matchesError = clause.loggedErrorPosition(named: source.text) != nil
        guard matchesAlias || matchesError else { return .unrelated }
        let declaration: AbsolutePosition
        if matchesAlias, let alias {
            declaration = alias.name.positionAfterSkippingLeadingTrivia
        } else if let position = clause.loggedErrorPosition(named: source.text) {
            declaration = position
        } else {
            return .unknown
        }
        guard source.isLogBinding(at: declaration, path: path, arguments: arguments) else { return .unknown }
        if let access {
            guard access.declName.baseName.text == "localizedDescription",
                  access.declName.baseName.refersToSystemSymbol(
                      named: "localizedDescription", inModules: ["Foundation"], in: path,
                      compilerArguments: arguments
                  ) else { return .unknown }
        }
        guard let field = LogPrivacyField(expression, binding: source.text, allowMember: true),
              field.isSDKField(at: declaration, path: path, arguments: arguments) else { return .unknown }
        return field.isPublic ? .publicError(field.privacy) : .privateError
    }
}

private struct CaughtErrorLog {
    let clauseID: SyntaxIdentifier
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
        clauseID = clause.id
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

    init?(_ segment: ExpressionSegmentSyntax, binding name: String, allowMember: Bool = false) {
        guard segment.expressions.count == 2, let value = segment.expressions.first, value.label == nil else {
            return nil
        }
        let memberBase = allowMember
            ? value.expression.as(MemberAccessExprSyntax.self)?.base?.as(DeclReferenceExprSyntax.self) : nil
        guard let ref = value.expression.as(DeclReferenceExprSyntax.self) ?? memberBase,
              ref.baseName.text == name, let policy = segment.expressions.last,
              policy.label?.text == "privacy" else { return nil }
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
        isSDKField(at: declaration.positionAfterSkippingLeadingTrivia, path: path, arguments: arguments)
    }

    func isSDKField(at position: AbsolutePosition, path: URL, arguments: [String]) -> Bool {
        binding.isLogBinding(at: position, path: path, arguments: arguments) &&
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
    var isUnconditionalCatch: Bool {
        if catchItems.isEmpty {
            return true
        }
        guard let item = catchItems.onlyElement, item.whereClause == nil,
              let binding = item.pattern?.as(ValueBindingPatternSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.let) else { return false }
        return binding.pattern.is(IdentifierPatternSyntax.self)
    }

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
