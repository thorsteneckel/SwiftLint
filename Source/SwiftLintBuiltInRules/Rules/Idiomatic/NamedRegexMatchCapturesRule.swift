import Foundation
import SwiftLintCore
import SwiftSyntax

struct NamedRegexMatchCapturesRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "named_regex_match_captures",
        name: "Named Regex Match Captures",
        description: "Use capture names when a caller distinguishes multiple groups of the same regex match",
        rationale: """
            A positional reference can change meaning when a capture group is inserted earlier in a pattern.
            Name the groups and access the names in typed Swift match output or with Foundation's range(withName:).
            Check other consumers before changing a pattern. RegexBuilder's typed Reference values already
            identify their captures.

            The analyzer follows a match and its immutable local aliases. It checks at least two distinct
            positive positions on the same match. The whole match at position zero and a single positional
            capture do not require naming.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            ##"func word(_ s: String) -> Substring? { s.wholeMatch(of: #/([a-z]+)/#)?.output.1 }"##,
        ]),
        triggeringExamples: #examples([
            ##"""
            func parts(_ s: String) {
                if let m = s.wholeMatch(of: ↓#/([a-z]+)-([0-9]+)/#) { _ = (m.output.1, m.output.2) }
            }
            """##,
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
        guard Set(visitor.accesses.map(\.index)).count > 1,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let context = Context(path: path, arguments: compilerArguments, constants: visitor.constants)
        var groups = [Origin: Set<Int>]()
        for access in visitor.accesses {
            if let origin = context.origin(of: access) {
                groups[origin, default: []].insert(access.index)
            }
        }
        let positions = Set(groups.compactMap { origin, indices in indices.count > 1 ? origin.pattern : nil })
        return positions.sorted().map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private struct Origin: Hashable {
        let match: AbsolutePosition
        let pattern: AbsolutePosition
    }

    private struct Context {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func origin(of access: Access) -> Origin? {
            guard let match = value(of: access.match)?.as(FunctionCallExprSyntax.self),
                  let method = match.calledExpression.as(MemberAccessExprSyntax.self),
                  let owner = resolved(method.declName.baseName), let property = resolved(access.member)
            else { return nil }
            let pattern: AbsolutePosition?
            if property == ["Swift", "Regex", "Match", "output"] {
                pattern = nativePattern(of: match, method: method, owner: owner)
            } else if property == ["Foundation", "NSTextCheckingResult", "range(at:)"],
                      owner == ["Foundation", "NSRegularExpression", "firstMatch(in:options:range:)"] {
                pattern = foundationPattern(of: method, index: access.index)
            } else {
                return nil
            }
            return pattern.map { Origin(match: match.positionAfterSkippingLeadingTrivia, pattern: $0) }
        }

        private func nativePattern(
            of match: FunctionCallExprSyntax, method: MemberAccessExprSyntax, owner: [String]
        ) -> AbsolutePosition? {
            let input: ExprSyntax?
            let supported = ["firstMatch", "wholeMatch", "prefixMatch"]
            guard supported.contains(method.declName.baseName.text) else { return nil }
            if owner == ["Swift", "Regex", method.declName.baseName.text + "(in:)"] {
                input = method.base
            } else if owner == ["Swift", "BidirectionalCollection", method.declName.baseName.text + "(of:)"] {
                input = match.arguments.onlyElement?.expression
            } else {
                return nil
            }
            guard let input, let literal = value(of: input)?.as(RegexLiteralExprSyntax.self) else { return nil }
            return literal.positionAfterSkippingLeadingTrivia
        }

        private func foundationPattern(of method: MemberAccessExprSyntax, index: Int) -> AbsolutePosition? {
            guard let receiver = method.base, let call = value(of: receiver)?.as(FunctionCallExprSyntax.self),
                  let name = call.arguments.first?.label, let symbol = resolved(name),
                  symbol == ["Foundation", "NSRegularExpression", "init(pattern:options:)"],
                  let pattern = StaticRegexPattern(call, allowedOptions: StaticRegexPattern.allICUOptions),
                  let count = pattern.foundationCaptureCount, index <= count else { return nil }
            return pattern.position
        }

        private func value(of expression: ExprSyntax) -> ExprSyntax? {
            var current = expression
            var seen = Set<Int>()
            while let next = constants.value(of: current, in: path, arguments: arguments, visited: &seen) {
                if let optional = next.as(OptionalChainingExprSyntax.self) {
                    current = optional.expression
                } else if let force = next.as(ForceUnwrapExprSyntax.self) {
                    current = force.expression
                } else if let attempt = next.as(TryExprSyntax.self) {
                    current = attempt.expression
                } else {
                    return next
                }
            }
            return nil
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }

    private struct Access {
        let match: ExprSyntax
        let member: TokenSyntax
        let index: Int
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var accesses = [Access]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: OptionalBindingConditionSyntax) { constants.record(node) }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            guard let index = Int(node.declName.baseName.text), index > 0,
                  let output = node.base?.as(MemberAccessExprSyntax.self), output.declName.baseName.text == "output",
                  let match = output.base else { return }
            accesses.append(Access(match: match, member: output.declName.baseName, index: index))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "range",
                  let match = member.base, let entry = node.arguments.onlyElement, entry.label?.text == "at",
                  let number = entry.expression.as(IntegerLiteralExprSyntax.self)?.literal.text,
                  let index = Int(number), index > 0 else { return }
            accesses.append(Access(match: match, member: member.declName.baseName, index: index))
        }
    }
}
