import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PlainStringRegexTestRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "plain_string_regex_test",
        name: "Plain String Regex Test",
        description: "Use a string comparison when a regex only tests for literal text",
        rationale: """
            A whole match of constant text can be expressed with string equality. A prefix match can use
            hasPrefix, and a search anywhere can use contains. The rule checks String and Substring in
            their default grapheme matching mode and verifies the suggested string operation in the compiler.

            Anchors, character classes, escapes, options, captured results, scalar matching and ICU patterns
            retain their regex semantics. An end anchor can match before a final newline.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            ##"func check(_ s: String) -> Bool { s.contains(#/a.+c/#) }"##,
        ]),
        triggeringExamples: #examples([
            ##"func check(_ s: String) -> Bool { s.↓contains(#/abc/#) }"##,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.tests.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.tests.compactMap { test in
            guard let receiver = types[test.base], ["Swift.String", "Swift.Substring"].contains(receiver),
                  test.usesStandardMatch(path: path, arguments: compilerArguments) else { return nil }
            let suggested = test.replacement()
            guard test.verifies(suggested, file: file, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: test.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Test the literal text with `\(suggested.source)`")
        }
    }

    private struct Replacement {
        let source: String
        let method: String
        let offset: Int
        let negates: Bool
    }

    private struct MatchTest {
        let expression: ExprSyntax
        let base: ExprSyntax
        let method: TokenSyntax
        let comparison: TokenSyntax?
        let literal: String

        init?(_ call: FunctionCallExprSyntax) {
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  !base.is(OptionalChainingExprSyntax.self),
                  let regex = call.arguments.onlyElement?.expression.as(RegexLiteralExprSyntax.self),
                  let pattern = StaticRegexPattern(regex)?.text, pattern.isNotEmpty,
                  !pattern.unicodeScalars.contains(where: {
                      "\\.^$|?*+()[]{}#".unicodeScalars.contains($0) || $0.properties.generalCategory == .control
                  }) else { return nil }
            method = member.declName.baseName
            self.base = base
            let quoted = String(reflecting: pattern)
            let parsed = Parser.parse(source: quoted).statements.onlyElement?.item.as(StringLiteralExprSyntax.self)
            guard parsed?.representedLiteralValue?.utf8.elementsEqual(pattern.utf8) == true else { return nil }
            literal = quoted
            if method.text == "contains" {
                expression = ExprSyntax(call)
                comparison = nil
            } else {
                guard ["wholeMatch", "firstMatch", "prefixMatch"].contains(method.text),
                      let infix = call.parent?.as(InfixOperatorExprSyntax.self),
                      infix.leftOperand.is(NilLiteralExprSyntax.self) ||
                      infix.rightOperand.is(NilLiteralExprSyntax.self),
                      let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                      ["==", "!="].contains(token.text) else { return nil }
                expression = ExprSyntax(infix)
                comparison = token
            }
        }

        func usesStandardMatch(path: URL, arguments: [String]) -> Bool {
            let function = method.text == "contains" ? "contains(_:)" : method.text + "(of:)"
            let symbol = ResolvedSymbolPath(at: method, in: path, compilerArguments: arguments, requiringSystem: true)
            guard symbol?.components == ["Swift", "BidirectionalCollection", function] else { return false }
            guard let comparison else { return true }
            let check = ResolvedSymbolPath(at: comparison, in: path, compilerArguments: arguments,
                                           requiringSystem: true)
            return check?.components == ["Swift", "Optional", comparison.text + "(_:_:)"]
        }

        func replacement() -> Replacement {
            let receiver = base.trimmedDescription
            let negative = comparison?.text == "=="
            if method.text == "wholeMatch" {
                let operation = negative ? "!=" : "=="
                let prefix = "(" + receiver + " "
                return Replacement(source: prefix + operation + " " + literal + ")", method: operation,
                                   offset: prefix.utf8.count, negates: false)
            }
            let operation = method.text == "prefixMatch" ? "hasPrefix" : "contains"
            let prefix = (negative ? "!" : "") + receiver + "."
            return Replacement(source: prefix + operation + "(" + literal + ")", method: operation,
                               offset: prefix.utf8.count, negates: negative)
        }

        func verifies(_ replacement: Replacement, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: replacement.source.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: source)
            func token(_ offset: Int) -> TokenSyntax? { tree.token(at: AbsolutePosition(utf8Offset: start + offset)) }
            guard let method = token(replacement.offset) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                func symbol(_ token: TokenSyntax) -> [String]? {
                    ResolvedSymbolPath(at: token, in: virtual, compilerArguments: inputs,
                                       requiringSystem: true)?.components
                }
                if replacement.negates {
                    guard let operation = token(0), symbol(operation) == ["Swift", "Bool", "!(_:)"]
                    else { return false }
                }
                guard let resolved = symbol(method), resolved.count == 3 else { return false }
                switch replacement.method {
                case "contains":
                    return ["Swift", "Foundation"].contains(resolved[0]) &&
                        resolved.suffix(2) == ["StringProtocol", "contains(_:)"]
                case "hasPrefix":
                    return resolved[0] == "Swift" && ["String", "Substring", "StringProtocol"].contains(resolved[1]) &&
                        resolved[2] == "hasPrefix(_:)"
                default:
                    let owners = ["String", "Substring", "StringProtocol", "Equatable"]
                    return resolved[0] == "Swift" && owners.contains(resolved[1]) &&
                        resolved[2] == replacement.method + "(_:_:)"
                }
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var tests = [MatchTest]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let test = MatchTest(node) {
                tests.append(test)
            }
        }
    }
}
