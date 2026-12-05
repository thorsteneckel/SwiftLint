import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct TolerantFoundationIntegerParsingRule: AnalyzerRule {
    var configuration = IntegerParserConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "tolerant_foundation_integer_parsing",
        name: "Tolerant Foundation Integer Parsing",
        description: "Distinguish invalid integer text from zero in parsers that promise strict input handling",
        rationale: """
            List the module-qualified names of strict integer parsers under `parser_functions`.
            NSString.integerValue accepts numeric prefixes, can stop at whitespace or suffixes, and returns
            zero for some invalid input. Swift.Int(String) returns nil when the entire string is not a
            representable base-ten integer. A configured function can return this nil or throw its own
            parsing error. Preserve Foundation's behavior in APIs that explicitly accept legacy input.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.parserFunctions.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.members.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.members.compactMap { member in
            guard types[member] == "Swift.Int",
                  let contract = IntegerParserResult(member, functions: configuration.parserFunctions,
                                                     path: path, arguments: compilerArguments),
                  let handling = Self.failureHandling(of: contract.owner, path: path, arguments: compilerArguments),
                  let property = ResolvedSymbolPath(at: member.declName.baseName, in: path,
                                                    compilerArguments: compilerArguments, requiringSystem: true),
                  let module = property.components.first, ["Foundation", "FoundationEssentials"].contains(module),
                  property.components.dropFirst().elementsEqual(["NSString", "integerValue"]),
                  Self.verifies(member, handling: handling, file: file, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Use a failable integer conversion and \(handling.rawValue) for invalid text"
            let location = Location(file: file, position: member.declName.baseName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private enum FailureHandling: String {
        case optional = "return nil"
        case throwing = "throw a parsing error"
    }

    private static func failureHandling(
        of owner: FunctionDeclSyntax, path: URL, arguments: [String]
    ) -> FailureHandling? {
        guard let type = owner.signature.returnClause?.type else { return nil }
        let optional = type.as(OptionalTypeSyntax.self)?.wrappedType
        let integer = optional ?? type
        let name = integer.as(IdentifierTypeSyntax.self)?.name ?? integer.as(MemberTypeSyntax.self)?.name
        guard let name, name.text == "Int",
              ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments, requiringSystem: true)?.components ==
                ["Swift", "Int"] else { return nil }
        if optional != nil {
            return .optional
        }
        guard let clause = owner.signature.effectSpecifiers?.throwsClause, clause.type == nil,
              clause.throwsSpecifier.text == "throws" else { return nil }
        return .throwing
    }

    private static func verifies(
        _ member: MemberAccessExprSyntax,
        handling: FailureHandling,
        file: SwiftLintFile,
        path: URL,
        arguments: [String]
    ) -> Bool {
        guard let base = member.base else { return false }
        let start = member.positionAfterSkippingLeadingTrivia
        let parse = "Swift.Int((\(base.trimmedDescription)) as Swift.String)"
        // A nonoptional result needs a value solely for type-checking this isolated preview.
        let replacement = handling == .optional ? parse : "(" + parse + " ?? 0)"
        var bytes = Array(file.contents.utf8)
        bytes.replaceSubrange(start.utf8Offset..<member.endPositionBeforeTrailingTrivia.utf8Offset,
                              with: replacement.utf8)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        let prefix = handling == .optional ? "Swift." : "(Swift."
        let offset = ByteCount(start.advanced(by: prefix.utf8.count))
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: offset, arguments: inputs
            )
            guard let info = try? request.sendIfNotDisabled() else { return false }
            let symbol = SourceKittenDictionary(info)
            return ([symbol] + symbol.secondarySymbols).contains {
                $0.symbolIdentifier == "s:s17FixedWidthIntegerPsEyxSgSScfc"
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var members = [MemberAccessExprSyntax]()

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if node.declName.baseName.text == "integerValue" {
                members.append(node)
            }
        }
    }
}
