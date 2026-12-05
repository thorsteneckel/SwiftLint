import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantModuleQualifierRule: AnalyzerRule {
    var configuration = RedundantModuleQualifierConfiguration()

    static let description = RuleDescription(
        identifier: "redundant_module_qualifier",
        name: "Redundant Module Qualification",
        description: "Omit the module prefix when the unqualified name resolves to the same declaration",
        rationale: """
            A module prefix can disambiguate types, functions and initializer overloads. For modules selected
            by the project, check that the shorter spelling type-checks and resolves to the same symbols.
            Add intentionally qualified names such as Swift.Int to excluded_symbols. A comment on the same
            or preceding line also preserves the written origin. Test modules and test imports are exempt.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "struct Entry { struct Int {}; let count: Swift.Int }",
            "let count: Swift.Int = 1 // Keep the module visible in this example.",
        ]),
        triggeringExamples: #examples([
            "\nlet count: ↓Swift.Int = 1",
            "\nfunc maxValue(_ a: Int, _ b: Int) -> Int { ↓Swift.max(a, b) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard configuration.modules.isNotEmpty, !Self.isTestModule(compilerArguments) else { return [] }
        let visitor = Visitor(converter: file.locationConverter, configuration: configuration)
        visitor.walk(file.syntaxTree)
        guard !visitor.importsTests, visitor.candidates.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let originalTypes = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            let line = file.locationConverter.location(for: candidate.module.positionAfterSkippingLeadingTrivia).line
            guard !visitor.commentedLines.contains(line), !visitor.commentedLines.contains(line - 1),
                  candidate.preservesResolution(bytes: bytes, path: path, arguments: compilerArguments,
                                                originalTypes: originalTypes) else { return nil }
            let location = Location(file: file, position: candidate.module.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static func isTestModule(_ arguments: [String]) -> Bool {
        guard let index = arguments.firstIndex(of: "-module-name"), index < arguments.count - 1 else { return false }
        let module = arguments[index + 1]
        return module.hasSuffix("Tests") || module == "XCTest" || module == "Testing"
    }
}

private extension RedundantModuleQualifierRule {
    struct Candidate {
        let module: TokenSyntax
        let member: TokenSyntax
        let expression: ExprSyntax?

        func preservesResolution(
            bytes: [UInt8], path: URL, arguments: [String], originalTypes: SourceKitExpressionTypes
        ) -> Bool {
            let start = module.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = member.positionAfterSkippingLeadingTrivia.utf8Offset
            guard start < end, end <= bytes.count,
                  let moduleInfo = Self.symbol(at: start, in: path, arguments: arguments),
                  moduleInfo.kind == "source.lang.swift.ref.module", moduleInfo.moduleName == module.text,
                  let info = Self.symbol(at: end, in: path, arguments: arguments), let original = Identity(info)
            else { return false }
            var preview = bytes
            preview.removeSubrange(start..<end)
            guard let source = String(bytes: preview, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                guard file.passesSourceKitTypeChecking(compilerArguments: args),
                      let symbol = Self.symbol(at: start, in: file, arguments: args), Identity(symbol) == original
                else { return false }
                guard let expression else { return true }
                let length = expression.endPositionBeforeTrailingTrivia.utf8Offset - end
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard length > 0, let type = originalTypes[expression] else { return false }
                return types[start..<(start + length)] == type
            }
        }

        private static func symbol(at offset: Int, in path: URL, arguments: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
    }

    struct Identity: Equatable {
        let usr: String
        let kind: String
        let module: String
        let secondary: [String]

        init?(_ info: SourceKittenDictionary) {
            guard let usr = info.value["key.usr"] as? String, let kind = info.kind,
                  let module = info.moduleName else { return nil }
            let secondary = info.secondarySymbols.compactMap { $0.value["key.usr"] as? String }
            guard secondary.count == info.secondarySymbols.count else { return nil }
            self.usr = usr
            self.kind = kind
            self.module = module
            self.secondary = secondary
        }
    }

    final class Visitor: SyntaxVisitor {
        let converter: SourceLocationConverter
        let configuration: RedundantModuleQualifierConfiguration
        var candidates = [Candidate]()
        var commentedLines = Set<Int>()
        var importsTests = false

        init(converter: SourceLocationConverter, configuration: RedundantModuleQualifierConfiguration) {
            self.converter = converter
            self.configuration = configuration
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: MemberTypeSyntax) {
            guard let base = node.baseType.as(IdentifierTypeSyntax.self), base.genericArgumentClause == nil
            else { return }
            record(module: base.name, member: node.name, expression: nil)
        }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            guard let base = node.base?.as(DeclReferenceExprSyntax.self), base.argumentNames == nil else { return }
            let call = node.parent?.as(FunctionCallExprSyntax.self)
            let invoked = call.flatMap { $0.calledExpression.id == node.id ? ExprSyntax($0) : nil }
            let expression = invoked ?? ExprSyntax(node)
            record(module: base.baseName, member: node.declName.baseName, expression: expression)
        }

        override func visitPost(_ node: ImportDeclSyntax) {
            if let module = node.path.first?.name.text, ["XCTest", "Testing"].contains(module) {
                importsTests = true
            }
        }

        override func visitPost(_ token: TokenSyntax) {
            collect(token.leadingTrivia, startingAt: token.position)
            collect(token.trailingTrivia, startingAt: token.endPositionBeforeTrailingTrivia)
        }

        private func record(module: TokenSyntax, member: TokenSyntax, expression: ExprSyntax?) {
            guard configuration.modules.contains(module.text),
                  !configuration.excludedSymbols.contains(module.text + "." + member.text),
                  converter.location(for: module.positionAfterSkippingLeadingTrivia).line ==
                      converter.location(for: member.positionAfterSkippingLeadingTrivia).line else { return }
            candidates.append(Candidate(module: module, member: member, expression: expression))
        }

        private func collect(_ trivia: Trivia, startingAt start: AbsolutePosition) {
            var position = start
            for piece in trivia {
                let end = position + piece.sourceLength
                if piece.isComment {
                    commentedLines.formUnion(converter.location(for: position).line...converter.location(for: end).line)
                }
                position = end
            }
        }
    }
}
