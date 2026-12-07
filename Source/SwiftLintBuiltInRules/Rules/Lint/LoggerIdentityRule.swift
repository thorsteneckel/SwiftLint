import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct LoggerIdentityRule: AnalyzerRule {
    var configuration = LoggerIdentityConfiguration()
    static let description = RuleDescription(
        identifier: "logger_identity",
        name: "Logger Identity",
        description: "Review OSLog Logger identifiers against an explicitly configured target policy",
        kind: .lint,
        nonTriggeringExamples: #examples(["let logger = Logger(subsystem: subsystem, category: category)"]),
        triggeringExamples: [], requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let moduleFlags = compilerArguments.indices.filter { compilerArguments[$0] == "-module-name" }
        guard moduleFlags.count == 1, let flag = moduleFlags.first, flag + 1 < compilerArguments.count,
              configuration.targetModules.contains(compilerArguments[flag + 1]), let path = file.path?.filepath else {
            return []
        }
        let visitor = LoggerIdentityVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            func cursor(_ position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
                try? Request.cursorInfoWithoutSymbolGraph(
                    file: path, offset: ByteCount(position), arguments: compilerArguments
                ).sendIfNotDisabled()
            }
            if let factory = candidate.factory, !configuration.approvedFactoryUSRs.isEmpty {
                guard let response = cursor(factory), let usr = response["key.usr"] as? String else { return nil }
                if configuration.approvedFactoryUSRs.contains(usr) {
                    return nil
                }
            }
            guard let response = cursor(candidate.position) else { return nil }
            let constructor: [String: any SourceKitRepresentable]?
            if let explicitInitializer = candidate.explicitInitializer {
                guard let resolved = cursor(explicitInitializer) else { return nil }
                constructor = resolved
            } else {
                constructor = nil
            }
            guard Self.isSystemLogger(response, constructor: constructor, named: candidate.named) else { return nil }
            if let subsystem = candidate.subsystem, let category = candidate.category,
               configuration.allowedSubsystems.contains(subsystem),
               configuration.allowedCategories.contains(category) {
                return nil
            }
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severityConfiguration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.position)))
        }
    }

    static func isSystemLogger(
        _ response: [String: any SourceKitRepresentable],
        constructor: [String: any SourceKitRepresentable]?,
        named: Bool
    ) -> Bool {
        guard let usr = response["key.usr"] as? String, usr == "s:2os6LoggerV" else { return false }
        let expected = named ? "s:2os6LoggerV9subsystem8categoryACSS_SStcfc" : "s:2os6LoggerVACycfc"
        if let constructor {
            guard let usr = constructor["key.usr"] as? String,
                  let system = constructor["key.is_system"] else { return false }
            return usr == expected && system.isEqualTo(true)
        }
        return SourceKittenDictionary(response).secondarySymbols.contains { symbol in
            guard let usr = symbol.value["key.usr"] as? String,
                  let system = symbol.value["key.is_system"] else { return false }
            return usr == expected && system.isEqualTo(true)
        }
    }
}

final class LoggerIdentityVisitor: SyntaxVisitor {
    struct Candidate {
        let position: AbsolutePosition
        let factory: AbsolutePosition?
        let explicitInitializer: AbsolutePosition?
        let named: Bool
        let subsystem: String?
        let category: String?
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let (name, initializer) = loggerTokens(node.calledExpression),
              node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty else { return }
        var subsystem: String?
        var category: String?
        if !node.arguments.isEmpty {
            guard node.arguments.count == 2, let first = node.arguments.first, let last = node.arguments.last,
                  first.label?.text == "subsystem", last.label?.text == "category",
                  let firstValue = literal(first.expression), let lastValue = literal(last.expression) else { return }
            subsystem = firstValue
            category = lastValue
        }
        var ancestor = node.parent
        var factory: AbsolutePosition?
        while let current = ancestor {
            if current.is(ClosureExprSyntax.self) || current.is(StructDeclSyntax.self) ||
                current.is(ClassDeclSyntax.self) || current.is(EnumDeclSyntax.self) ||
                current.is(ActorDeclSyntax.self) || current.is(ExtensionDeclSyntax.self) {
                break
            }
            if let function = current.as(FunctionDeclSyntax.self) {
                factory = function.name.positionAfterSkippingLeadingTrivia
                break
            }
            ancestor = current.parent
        }
        candidates.append(Candidate(position: name.positionAfterSkippingLeadingTrivia, factory: factory,
                                    explicitInitializer: initializer?.positionAfterSkippingLeadingTrivia,
                                    named: !node.arguments.isEmpty, subsystem: subsystem, category: category))
    }

    private func loggerTokens(_ expression: ExprSyntax) -> (TokenSyntax, TokenSyntax?)? {
        if let name = expression.as(DeclReferenceExprSyntax.self), name.baseName.text == "Logger" {
            return (name.baseName, nil)
        }
        guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
        if member.declName.baseName.text == "init", let base = member.base,
           let (name, nested) = loggerTokens(base), nested == nil {
            return (name, member.declName.baseName)
        }
        if member.declName.baseName.text == "Logger",
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "os" {
            return (member.declName.baseName, nil)
        }
        return nil
    }

    private func literal(_ expression: ExprSyntax) -> String? {
        expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }
}
