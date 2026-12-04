import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ManualVersionComponentsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "manual_version_components",
        name: "Manual Version Components",
        description: "Use structured version information instead of mapping dotted version text to integers",
        rationale: """
            Splitting "2.0.0-beta.1" on dots and converting each piece to an integer loses the prerelease
            identifier. A localized operating-system description can also include words and a build number.
            Use the package Version's components or compare the Version directly. For an operating-system API
            check, use `#available`. If numeric OS components are needed, ProcessInfo provides operatingSystemVersion.
            The rule checks known version APIs. A build identifier or vendor-specific format can require its own parser.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let values = \"1.2.3\".split(separator: \".\").compactMap { Int($0) }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let text = ProcessInfo.processInfo.operatingSystemVersionString
            let values = text.split(separator: ".").↓compactMap { Int($0) }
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
        guard !visitor.candidates.isEmpty else { return [] }
        let resolver = VersionStringOrigins(path: path, arguments: compilerArguments, constants: visitor.constants)
        let integers = integerInitializers(in: file, path: path, arguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard integers.contains(candidate.constructor.positionAfterSkippingLeadingTrivia),
                  resolver.operand(candidate.source) == .version,
                  resolver.resolved(candidate.mapping) == ["Swift", "Array", candidate.mapping.text + "(_:)"],
                  candidate.isStandardSplit(using: resolver) else { return nil }
            let location = Location(file: file, position: candidate.mapping.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func integerInitializers(in file: SwiftLintFile, path: URL, arguments: [String]) -> Set<AbsolutePosition> {
        guard let response = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
        else { return [] }
        let initializers = [
            "s:s17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufc", "s:s17FixedWidthIntegerPsEyxSgSScfc",
        ]
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor", let usr = entity.usr,
                  initializers.contains(usr), let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }
}

private extension ManualVersionComponentsRule {
    struct Candidate {
        let mapping: TokenSyntax
        let split: TokenSyntax
        let source: ExprSyntax
        let constructor: TokenSyntax

        func isStandardSplit(using resolver: VersionStringOrigins) -> Bool {
            let symbol = resolver.resolved(split)
            if split.text == "split" {
                return symbol == ["Swift", "String", "split(separator:maxSplits:omittingEmptySubsequences:)"]
            }
            return symbol == ["Foundation", "StringProtocol", "components(separatedBy:)"]
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var candidates = [Candidate]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let map = node.calledExpression.as(MemberAccessExprSyntax.self),
                  ["compactMap", "map"].contains(map.declName.baseName.text),
                  let splitCall = map.base?.as(FunctionCallExprSyntax.self),
                  let split = splitCall.calledExpression.as(MemberAccessExprSyntax.self), let source = split.base,
                  let item = splitCall.arguments.onlyElement,
                  item.label?.text == ["split": "separator", "components": "separatedBy"][split.declName.baseName.text],
                  item.label != nil,
                  item.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == ".",
                  let constructor = integerMapping(in: node) else { return }
            candidates.append(Candidate(mapping: map.declName.baseName, split: split.declName.baseName,
                                        source: source, constructor: constructor))
        }

        private func integerMapping(in call: FunctionCallExprSyntax) -> TokenSyntax? {
            if let item = call.arguments.onlyElement, item.label == nil, call.trailingClosure == nil,
               let member = item.expression.as(MemberAccessExprSyntax.self),
               member.base?.trimmedDescription == "Int", member.declName.baseName.text == "init" {
                return member.declName.baseName
            }
            guard call.arguments.isEmpty, let closure = call.trailingClosure, closure.signature == nil,
                  let statement = closure.statements.onlyElement,
                  let expression = statement.item.as(ExprSyntax.self) ??
                    statement.item.as(ReturnStmtSyntax.self)?.expression else { return nil }
            let conversion: ExprSyntax
            if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3,
               sequence.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator.text == "??",
               sequence.elements.last?.is(IntegerLiteralExprSyntax.self) == true, let first = sequence.elements.first {
                conversion = first
            } else {
                conversion = expression
            }
            guard let invocation = conversion.as(FunctionCallExprSyntax.self),
                  let argument = invocation.arguments.onlyElement,
                  argument.label == nil, argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "$0",
                  let token = invocation.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  token.text == "Int" else { return nil }
            return token
        }
    }
}
