import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct GuardedStringAffixRemovalRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "guarded_string_affix_removal",
        name: "Guarded String Affix Removal",
        description: "Use a character-based drop to remove a checked string prefix or suffix",
        rationale: """
            A checked affix can be removed with dropFirst or dropLast using the same character count.
            Keep the match guard and its fallback when extracting a reusable operation. The rule checks
            the String, range and index operations with the compiler and validates the proposed drop.
            A variable suffix requires an explicit nonempty check. Byte-oriented parsing and string
            normalization retain their separate contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func payload(_ text: String) -> Substring {
                if text.hasPrefix("id:") { return text.dropFirst(3) }
                return text[...]
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func payload(_ text: String) -> Substring {
                if text.hasPrefix("id:") { return ↓text[text.index(text.startIndex, offsetBy: "id:".count)...] }
                return text[...]
            }
            """,
            """
            func name(_ text: String) -> Substring {
                if text.hasSuffix(".txt") { return ↓text[..<text.index(text.endIndex, offsetBy: -".txt".count)] }
                return text[...]
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.sites.compactMap { site in
            guard site.preservesSemantics(in: file, path: path, arguments: compilerArguments) else { return nil }
            let reason = "Remove the matched affix with `\(site.replacement)` and keep the existing match guard"
            let location = Location(file: file, position: site.slice.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: IfExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private extension GuardedStringAffixRemovalRule {
    struct Site {
        let slice: SubscriptCallExprSyntax
        let source: TokenSyntax
        let variable: TokenSyntax?
        let method: TokenSyntax
        let count: MemberAccessExprSyntax
        let symbols: [(TokenSyntax, String)]
        let prefix: Bool

        var drop: String { prefix ? "dropFirst" : "dropLast" }
        var replacement: String { source.text + "." + drop + "(" + count.trimmedDescription + ")" }

        init?(_ node: IfExprSyntax) {
            let conditions = node.conditions.compactMap { $0.condition.as(ExprSyntax.self) }
            guard conditions.count == node.conditions.count, (1...2).contains(conditions.count),
                  let test = conditions.compactMap({ $0.as(FunctionCallExprSyntax.self) }).onlyElement,
                  let match = test.calledExpression.as(MemberAccessExprSyntax.self),
                  ["hasPrefix", "hasSuffix"].contains(match.declName.baseName.text),
                  let source = match.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                  let affix = test.arguments.onlyElement?.expression, let operand = Affix(affix),
                  let slice = Self.returnedSlice(node), slice.calledExpression.isReference(to: source),
                  let range = slice.arguments.onlyElement?.expression else { return nil }
            let method = match.declName.baseName
            let prefix = method.text == "hasPrefix"
            let nonempty = conditions.compactMap { value -> [(TokenSyntax, String)]? in
                guard let negation = value.as(PrefixOperatorExprSyntax.self), negation.operator.text == "!",
                      let member = negation.expression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "isEmpty", let base = member.base, operand.matches(base)
                else { return nil }
                return [(member.declName.baseName, "isEmpty"), (negation.operator, "!(_:)")]
            }
            guard nonempty.count == conditions.count - 1, prefix || operand.variable == nil || nonempty.isNotEmpty,
                  let bound = Bound(range, prefix: prefix, source: source, operand: operand) else { return nil }
            self.slice = slice
            self.source = source
            self.variable = operand.variable
            self.method = method
            self.count = bound.count
            self.prefix = prefix
            symbols = bound.symbols + [(slice.leftSquare, "subscript(_:)")] + nonempty.joined()
        }

        func preservesSemantics(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let usr = prefix ? "s:SS9hasPrefixySbSSF" : "s:SS9hasSuffixySbSSF"
            guard path.affixSymbol(at: method.positionAfterSkippingLeadingTrivia.utf8Offset, arguments: arguments)?
                    .symbolIdentifier == usr,
                  source.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
                  variable?.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments) != false,
                  symbols.allSatisfy({ token, name in
                      token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
                  })
            else { return false }
            let offset = slice.positionAfterSkippingLeadingTrivia.utf8Offset
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(offset..<slice.endPositionBeforeTrailingTrivia.utf8Offset, with: replacement.utf8)
            guard let text = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: text, compilerArguments: arguments) { virtual, inputs in
                let symbol = virtual.affixSymbol(at: offset + source.text.utf8.count + 1, arguments: inputs)
                return symbol?.moduleName == "Swift" && symbol?.name == drop + "(_:)"
            }
        }

        private static func returnedSlice(_ node: IfExprSyntax) -> SubscriptCallExprSyntax? {
            guard let statement = node.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
                  let value = statement.expression else { return nil }
            if let slice = value.as(SubscriptCallExprSyntax.self) {
                return slice
            }
            guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, argument.label == nil else { return nil }
            return argument.expression.as(SubscriptCallExprSyntax.self)
        }
    }

    struct Bound {
        let count: MemberAccessExprSyntax
        let symbols: [(TokenSyntax, String)]

        init?(_ range: ExprSyntax, prefix: Bool, source: TokenSyntax, operand: Affix) {
            let postfix = range.as(PostfixOperatorExprSyntax.self)
            let unary = range.as(PrefixOperatorExprSyntax.self)
            guard let operation = prefix ? postfix?.operator : unary?.operator,
                  operation.text == (prefix ? "..." : "..<"),
                  let index = (prefix ? postfix?.expression : unary?.expression)?.as(FunctionCallExprSyntax.self),
                  let member = index.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "index", member.base?.isReference(to: source) == true,
                  index.arguments.count == 2, let first = index.arguments.first, first.label == nil,
                  let edge = first.expression.as(MemberAccessExprSyntax.self),
                  edge.base?.isReference(to: source) == true,
                  edge.declName.baseName.text == (prefix ? "startIndex" : "endIndex"),
                  let distance = index.arguments.last, distance.label?.text == "offsetBy" else { return nil }
            let negation = distance.expression.as(PrefixOperatorExprSyntax.self)
            guard prefix || negation?.operator.text == "-",
                  let count = (prefix ? distance.expression : negation?.expression)?.as(MemberAccessExprSyntax.self),
                  count.declName.baseName.text == "count", let base = count.base, operand.matches(base)
            else { return nil }
            self.count = count
            symbols = [
                (operation, operation.text + "(_:)"),
                (member.declName.baseName, "index(_:offsetBy:)"),
                (edge.declName.baseName, edge.declName.baseName.text),
                (count.declName.baseName, "count"),
            ] + (negation.map { [($0.operator, "-(_:)")] } ?? [])
        }
    }

    enum Affix {
        case literal(String)
        case binding(TokenSyntax)

        var variable: TokenSyntax? {
            if case let .binding(token) = self {
                return token
            }
            return nil
        }

        init?(_ value: ExprSyntax) {
            if let token = value.as(DeclReferenceExprSyntax.self)?.baseName {
                self = .binding(token)
            } else if let text = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue, text.isNotEmpty {
                self = .literal(text)
            } else {
                return nil
            }
        }

        func matches(_ value: ExprSyntax) -> Bool {
            switch self {
            case let .binding(token): value.isReference(to: token)
            case let .literal(text):
                value.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.utf8.elementsEqual(text.utf8) == true
            }
        }
    }
}

private extension ExprSyntax {
    func isReference(to token: TokenSyntax) -> Bool {
        `as`(DeclReferenceExprSyntax.self)?.baseName.text.utf8.elementsEqual(token.text.utf8) == true
    }
}

private extension URL {
    func affixSymbol(at offset: Int, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
