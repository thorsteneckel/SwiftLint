import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PairedCharacterSetTrimRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let exampleHelpers = """
        import Foundation
        private func leading(_ text: String, _ set: CharacterSet) -> String {
            String(text.unicodeScalars.drop(while: set.contains))
        }
        private func trailing(_ text: String, _ set: CharacterSet) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.reversed().drop(while: set.contains).reversed()))
        }

        """

    static let description = RuleDescription(
        identifier: "paired_character_set_trim",
        name: "Paired Character Set Trim",
        description: "Use one Foundation trim when both helpers remove the same Unicode scalars at opposite ends",
        rationale: """
            Foundation's trimmingCharacters(in:) removes leading and trailing members of one CharacterSet.
            The analyzer inspects both helper bodies and verifies their selected Unicode-scalar operations.
            The sets must refer to the same immutable binding or standard whitespace or newline property.
            Keep distinct sets and grapheme-based helpers separate. A set of ASCII spaces preserves newlines.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: [
            Example(code: exampleHelpers + """
                func clean(_ text: String) -> String { leading(trailing(text, .newlines), .whitespaces) }
                """),
        ],
        triggeringExamples: [
            Example(code: exampleHelpers + """
                func clean(_ text: String) -> String { ↓leading(trailing(text, .whitespaces), .whitespaces) }
                """),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.helpers.count >= 2, visitor.sites.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let referenced = Set(visitor.sites.flatMap { [$0.outerName.text, $0.innerName.text] })
        var directions = [String: Direction]()
        for helper in visitor.helpers where referenced.contains(helper.name.text) {
            if let usr = helper.verifiedUSR(path: path, arguments: compilerArguments) {
                directions[usr] = helper.direction
            }
        }
        guard Set(directions.values).count == 2 else { return [] }
        return visitor.sites.compactMap { site in
            guard site.preserves(directions: directions, file: file, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: site.outerName.positionAfterSkippingLeadingTrivia)
            let reason = "Use `\(site.replacement)` to trim both ends with the same CharacterSet"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var helpers = [Helper]()
        var sites = [Site]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let helper = Helper(node) {
                helpers.append(helper)
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private extension PairedCharacterSetTrimRule {
    enum Direction { case leading, trailing }

    struct Helper {
        let name: TokenSyntax
        let text: TokenSyntax
        let set: TokenSyntax
        let result: TokenSyntax
        let tokens: [TokenSyntax]
        let direction: Direction

        init?(_ function: FunctionDeclSyntax) {
            guard function.attributes.isEmpty, function.signature.effectSpecifiers == nil,
                  function.genericParameterClause == nil, function.genericWhereClause == nil,
                  function.signature.parameterClause.parameters.count == 2,
                  let first = function.signature.parameterClause.parameters.first,
                  let second = function.signature.parameterClause.parameters.last,
                  first.attributes.isEmpty, second.attributes.isEmpty,
                  first.type.is(IdentifierTypeSyntax.self), second.type.is(IdentifierTypeSyntax.self),
                  let resultType = function.signature.returnClause?.type,
                  let result = resultType.as(IdentifierTypeSyntax.self)?.name ??
                      resultType.as(MemberTypeSyntax.self)?.name,
                  let statement = function.body?.statements.onlyElement,
                  let value = statement.item.as(ReturnStmtSyntax.self)?.expression ?? statement.item.as(ExprSyntax.self)
            else { return nil }
            let text = first.secondName ?? first.firstName
            let set = second.secondName ?? second.firstName
            let tokens = Array(value.tokens(viewMode: .sourceAccurate))
            let spellings = tokens.map(\.text)
            let reserved = ["String", "unicodeScalars", "drop", "while", "contains", "reversed", "UnicodeScalarView"]
            guard !reserved.contains(text.text), !reserved.contains(set.text) else { return nil }
            let base = [text.text, ".", "unicodeScalars"]
            let drop = [".", "drop", "(", "while", ":", set.text, ".", "contains", ")"]
            let reverse = [".", "reversed", "(", ")"]
            if spellings == ["String", "("] + base + drop + [")"] {
                direction = .leading
            } else {
                let start = ["String", "(", "String", ".", "UnicodeScalarView", "("]
                guard spellings == start + base + reverse + drop + reverse + [")", ")"] else { return nil }
                direction = .trailing
            }
            self.name = function.name
            self.text = text
            self.set = set
            self.result = result
            self.tokens = tokens
        }

        func verifiedUSR(path: URL, arguments: [String]) -> String? {
            guard let function = path.symbol(at: name, arguments: arguments),
                  function.kind == "source.lang.swift.decl.function.free",
                  path.symbol(at: result, arguments: arguments)?.value["key.typeusr"] as? String == "$sSSmD"
            else { return nil }
            for (index, token) in tokens.enumerated() {
                switch token.text {
                case text.text, set.text:
                    let definition = token.text == text.text ? text : set
                    let symbol = path.symbol(at: token, arguments: arguments)
                    let offset = Int64(definition.positionAfterSkippingLeadingTrivia.utf8Offset)
                    guard symbol?.value["key.offset"] as? Int64 == offset else { return nil }
                case "String", "UnicodeScalarView", "unicodeScalars", "drop", "reversed", "contains":
                    guard let symbol = path.symbol(at: token, arguments: arguments),
                          symbol.isSystemTrimOperation(token.text) else { return nil }
                    if ["String", "UnicodeScalarView"].contains(token.text), tokens[index + 1].text == "(" {
                        guard symbol.secondarySymbols.contains(where: {
                            $0.moduleName == "Swift" && $0.name == "init(_:)"
                        }) else { return nil }
                    }
                default: continue
                }
            }
            return function.symbolIdentifier
        }
    }

    struct Site {
        let call: FunctionCallExprSyntax
        let outerName: TokenSyntax
        let innerName: TokenSyntax
        let text: TokenSyntax
        let firstSet: ExprSyntax
        let secondSet: ExprSyntax

        var replacement: String { text.text + ".trimmingCharacters(in: " + firstSet.trimmedDescription + ")" }

        init?(_ call: FunctionCallExprSyntax) {
            guard let outer = call.calledExpression.as(DeclReferenceExprSyntax.self), call.arguments.count == 2,
                  call.trailingClosure == nil,
                  let inner = call.arguments.first?.expression.as(FunctionCallExprSyntax.self),
                  let innerRef = inner.calledExpression.as(DeclReferenceExprSyntax.self), inner.arguments.count == 2,
                  inner.trailingClosure == nil,
                  let text = inner.arguments.first?.expression.as(DeclReferenceExprSyntax.self),
                  let firstSet = inner.arguments.last?.expression, let secondSet = call.arguments.last?.expression
            else { return nil }
            self.call = call
            outerName = outer.baseName
            innerName = innerRef.baseName
            self.text = text.baseName
            self.firstSet = firstSet
            self.secondSet = secondSet
        }

        func preserves(directions: [String: Direction], file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            guard let outer = path.symbol(at: outerName, arguments: arguments)?
                    .symbolIdentifier.flatMap({ directions[$0] }),
                  let inner = path.symbol(at: innerName, arguments: arguments)?
                    .symbolIdentifier.flatMap({ directions[$0] }),
                  outer != inner, text.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
                  let first = setIdentity(firstSet, file: file, path: path, arguments: arguments),
                  first == setIdentity(secondSet, file: file, path: path, arguments: arguments) else { return false }
            var bytes = Array(file.contents.utf8)
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            bytes.replaceSubrange(start..<call.endPositionBeforeTrailingTrivia.utf8Offset, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let symbol = virtual.trimSymbol(at: start + text.text.utf8.count + 1, arguments: inputs)
                return symbol?.isSystemTrimOperation("trimmingCharacters") == true
            }
        }

        private func setIdentity(_ value: ExprSyntax, file: SwiftLintFile, path: URL, arguments: [String]) -> String? {
            if let ref = value.as(DeclReferenceExprSyntax.self),
               ref.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments) {
                return path.symbol(at: ref.baseName, arguments: arguments)?.symbolIdentifier
            }
            guard let member = value.as(MemberAccessExprSyntax.self),
                  ["whitespaces", "whitespacesAndNewlines", "newlines"].contains(member.declName.baseName.text),
                  let symbol = path.symbol(at: member.declName.baseName, arguments: arguments),
                  symbol.isSystemTrimOperation(member.declName.baseName.text) else { return nil }
            if let base = member.base {
                guard let token = base.as(DeclReferenceExprSyntax.self)?.baseName,
                      path.symbol(at: token, arguments: arguments)?.isSystemTrimOperation("CharacterSet") == true
                else { return nil }
            }
            return symbol.symbolIdentifier
        }
    }
}

private extension SourceKittenDictionary {
    func isSystemTrimOperation(_ spelling: String) -> Bool {
        guard value["key.is_system"]?.isEqualTo(true) == true else { return false }
        if moduleName == "Swift" {
            let identifiers = [
                "String": "s:SS",
                "UnicodeScalarView": "s:SS17UnicodeScalarViewV",
                "unicodeScalars": "s:SS14unicodeScalarsSS17UnicodeScalarViewVvp",
            ]
            if let expected = identifiers[spelling] {
                return symbolIdentifier == expected
            }
            return ["drop": "drop(while:)", "reversed": "reversed()"][spelling] == name && name != nil
        }
        guard ["Foundation", "FoundationEssentials"].contains(moduleName ?? "") else { return false }
        switch spelling {
        case "CharacterSet": return kind?.hasSuffix(".struct") == true &&
            symbolIdentifier?.hasSuffix("12CharacterSetV") == true
        case "contains": return symbolIdentifier?.hasSuffix("12CharacterSetV8containsySbs7UnicodeO6ScalarVF") == true
        case "trimmingCharacters": return name == "trimmingCharacters(in:)"
        default: return name == spelling
        }
    }
}

private extension URL {
    func symbol(at token: TokenSyntax, arguments: [String]) -> SourceKittenDictionary? {
        trimSymbol(at: token.positionAfterSkippingLeadingTrivia.utf8Offset, arguments: arguments)
    }

    func trimSymbol(at offset: Int, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
