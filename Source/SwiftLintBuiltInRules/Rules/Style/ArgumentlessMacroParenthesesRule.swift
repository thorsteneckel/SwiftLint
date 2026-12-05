import Foundation
import SwiftLintCore
import SwiftSyntax

struct ArgumentlessMacroParenthesesRule: AnalyzerRule {
    var configuration = ArgumentlessMacroParenthesesConfiguration()

    static let description = RuleDescription(
        identifier: "argumentless_macro_parentheses",
        name: "Argumentless Macro Parentheses",
        description: "Use the configured parentheses style for supported macros without arguments",
        rationale: """
            Testing.Test, Testing.Suite and Observation.Observable accept the same argumentless invocation
            with or without parentheses. Choose one spelling for these macros on their own attribute line.
            The compiler must accept both forms and resolve the same toolchain macro overload. Set
            prefer_parentheses to true to require the parentheses. Other macros may inspect their syntax.
            Display names, traits, test case arguments and comments are preserved.
            """,
        kind: .style,
        minSwiftVersion: .fiveDotNine,
        nonTriggeringExamples: #examples([
            """
            import Observation
            @available(macOS 14, iOS 17, tvOS 17, watchOS 10, *)
            @Observable
            final class State { var value = 0 }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Observation
            @available(macOS 14, iOS 17, tvOS 17, watchOS 10, *)
            @Observable↓()
            final class State { var value = 0 }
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let candidates = visitor.candidates.filter { $0.hasParentheses != configuration.preferParentheses }
        guard candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let bytes = Array(file.contents.utf8)
        return candidates.compactMap { site in
            guard let usr = site.node.atSign.systemMacroUSR(in: path, arguments: compilerArguments),
                  Self.knownMacros.contains(usr), let source = site.alternative(bytes) else { return nil }
            let valid = path.withTypeCheckedBuffer(contents: source, compilerArguments: compilerArguments) {
                site.node.atSign.systemMacroUSR(in: $0, arguments: $1) == usr
            }
            guard valid else { return nil }
            let position = site.node.leftParen?.positionAfterSkippingLeadingTrivia ??
                site.name.endPositionBeforeTrailingTrivia
            let reason = configuration.preferParentheses ? "Add empty parentheses" : "Omit empty parentheses"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }

    private static let knownMacros: Set<String> = [
        "s:7Testing4TestyyAA0B5Trait_pd_tcfm",
        "s:7Testing5SuiteyyAA0B5Trait_pd_tcfm",
        "s:11Observation10Observableyycfm",
    ]

    private final class Visitor: SyntaxVisitor {
        var candidates = [Site]()

        override func visitPost(_ node: AttributeSyntax) {
            if let site = Site(node) {
                candidates.append(site)
            }
        }
    }
}

private extension ArgumentlessMacroParenthesesRule {
    struct Site {
        let node: AttributeSyntax
        let name: TokenSyntax

        var hasParentheses: Bool { node.leftParen != nil }

        init?(_ node: AttributeSyntax) {
            guard !node.hasError,
                  let name = node.attributeName.as(IdentifierTypeSyntax.self)?.name ??
                      node.attributeName.as(MemberTypeSyntax.self)?.name,
                  ["Test", "Suite", "Observable"].contains(name.text),
                  node.arguments?.as(LabeledExprListSyntax.self)?.isEmpty ?? (node.arguments == nil),
                  (node.leftParen == nil) == (node.rightParen == nil) else { return nil }
            self.node = node
            self.name = name
        }

        func alternative(_ bytes: [UInt8]) -> String? {
            let attributeStart = node.atSign.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.endPositionBeforeTrailingTrivia.utf8Offset
            let start = name.endPositionBeforeTrailingTrivia.utf8Offset
            let blank: (UInt8) -> Bool = { $0 == 32 || $0 == 9 }
            let newline: (UInt8) -> Bool = { $0 == 10 || $0 == 13 }
            guard bytes[..<attributeStart].reversed().prefix(while: { !newline($0) }).allSatisfy(blank),
                  bytes[end...].prefix(while: { !newline($0) }).allSatisfy(blank) else { return nil }
            if hasParentheses {
                let unused = bytes[start..<end].filter { !blank($0) }
                guard unused == Array("()".utf8) else { return nil }
            }
            var result = bytes
            result.replaceSubrange(start..<end, with: (hasParentheses ? "" : "()").utf8)
            return String(bytes: result, encoding: .utf8)
        }
    }
}
