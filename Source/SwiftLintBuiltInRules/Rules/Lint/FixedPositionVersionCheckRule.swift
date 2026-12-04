import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FixedPositionVersionCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "fixed_position_version_check",
        name: "Fixed-position Version Check",
        description: "Use structured version components instead of a fixed character position in a version check",
        rationale: """
            Reading one character as the major or minor version fails when a component grows to two digits.
            Use the structured SwiftPM Version or ProcessInfo operatingSystemVersion where available. To
            guard an operating-system API, use `#available`. Swift language mode and compiler requirements
            belong in `#if swift` and `#if compiler` conditions, respectively.

            The rule follows known system, package and bundle version strings into comparisons or numeric
            conversions. Display-only truncation and parsers for external tools may have other contracts.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            Example(code: """
            import Foundation
            func check(_ title: String) {
                _ = title.prefix(1) == "1"
            }
            """),
        ],
        triggeringExamples: [
            Example(code: """
            import Foundation
            func check() {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
                _ = version.↓prefix(1) == "1"
            }
            """),
        ],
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
        let origins = VersionStringOrigins(path: path, arguments: compilerArguments, constants: visitor.constants)
        let positions = visitor.positions(in: file, using: origins)
        return positions.sorted().map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}

private extension FixedPositionVersionCheckRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        private var comparisons = [InfixOperatorExprSyntax]()
        private var conversions = [(name: TokenSyntax, input: ExprSyntax)]()
        private var digitReads = [(name: TokenSyntax, input: ExprSyntax)]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard let operation = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!=", "<", ">", "<=", ">="].contains(operation.text) else { return }
            comparisons.append(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.lastToken(viewMode: .sourceAccurate), name.text == "Int",
                  let item = node.arguments.onlyElement, item.label == nil else { return }
            conversions.append((name, item.expression))
        }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            guard node.declName.baseName.text == "wholeNumberValue", let input = node.base else { return }
            digitReads.append((node.declName.baseName, input.as(OptionalChainingExprSyntax.self)?.expression ?? input))
        }

        func positions(in file: SwiftLintFile, using origins: VersionStringOrigins) -> Set<AbsolutePosition> {
            let resolver = Resolver(origins: origins)
            var positions = Set<AbsolutePosition>()
            for comparison in comparisons {
                guard let operation = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator else { continue }
                let left = comparison.leftOperand
                let right = comparison.rightOperand
                let position = resolver.isVersionFragment(right) ? resolver.offset(left) : nil
                let matched = position ?? (resolver.isVersionFragment(left) ? resolver.offset(right) : nil)
                guard let matched, let symbol = origins.resolved(operation), symbol.count == 3, symbol[0] == "Swift",
                      ["Equatable", "Comparable", "Optional", "Character", "Substring", "String"].contains(symbol[1]),
                      symbol[2] == operation.text + "(_:_:)" else { continue }
                positions.insert(matched)
            }
            for read in digitReads {
                if let offset = resolver.offset(read.input),
                   origins.resolved(read.name) == ["Swift", "Character", "wholeNumberValue"] {
                    positions.insert(offset)
                }
            }
            let candidates = conversions.compactMap { conversion -> (AbsolutePosition, AbsolutePosition)? in
                guard let offset = resolver.offset(conversion.input) else { return nil }
                return (conversion.name.positionAfterSkippingLeadingTrivia, offset)
            }
            if !candidates.isEmpty {
                let initializers = origins.integerInitializers(in: file)
                positions.formUnion(candidates.compactMap { initializers.contains($0.0) ? $0.1 : nil })
            }
            return positions
        }
    }

    struct Resolver {
        let origins: VersionStringOrigins

        func isVersionFragment(_ expression: ExprSyntax) -> Bool {
            guard let text = immutable(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                return false
            }
            return text.wholeMatch(of: #/[0-9]+(?:\.[0-9]+)*/#) != nil
        }

        func offset(_ expression: ExprSyntax) -> AbsolutePosition? {
            guard let value = immutable(expression) else { return nil }
            if let call = value.as(FunctionCallExprSyntax.self),
               let method = call.calledExpression.as(MemberAccessExprSyntax.self), let input = method.base,
               let amount = call.arguments.onlyElement, amount.label == nil, isCount(amount.expression),
               origins.operand(input) == .version,
               origins.resolved(method.declName.baseName) == ["Swift", "String", "prefix(_:)"] {
                return method.declName.baseName.positionAfterSkippingLeadingTrivia
            }
            if let member = value.as(MemberAccessExprSyntax.self), let base = member.base,
               member.declName.baseName.text == "first" {
                let first = origins.resolved(member.declName.baseName)
                if first == ["Swift", "String", "first"], origins.operand(base) == .version {
                    return member.declName.baseName.positionAfterSkippingLeadingTrivia
                }
                if first == ["Swift", "Substring", "first"],
                   let call = immutable(base)?.as(FunctionCallExprSyntax.self),
                   let drop = call.calledExpression.as(MemberAccessExprSyntax.self), let input = drop.base,
                   call.arguments.isEmpty || call.arguments.onlyElement.map({ isCount($0.expression) }) == true,
                   origins.resolved(drop.declName.baseName) == ["Swift", "String", "dropFirst(_:)"],
                   origins.operand(input) == .version {
                    return member.declName.baseName.positionAfterSkippingLeadingTrivia
                }
            }
            guard let subscriptCall = value.as(SubscriptCallExprSyntax.self),
                  let item = subscriptCall.arguments.onlyElement,
                  origins.operand(subscriptCall.calledExpression) == .version,
                  origins.resolved(subscriptCall.leftSquare) == ["Swift", "String", "subscript(_:)"],
                  isFixedIndex(item.expression, for: subscriptCall.calledExpression) else { return nil }
            return subscriptCall.leftSquare.positionAfterSkippingLeadingTrivia
        }

        private func isFixedIndex(_ expression: ExprSyntax, for source: ExprSyntax) -> Bool {
            guard let value = immutable(expression) else { return false }
            let start: ExprSyntax
            if let call = value.as(FunctionCallExprSyntax.self),
               let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.base?.trimmedDescription == source.trimmedDescription, let first = call.arguments.first,
               let last = call.arguments.last, last.label?.text == "offsetBy", call.arguments.count == 2,
               isCount(last.expression),
               origins.resolved(member.declName.baseName) == ["Swift", "String", "index(_:offsetBy:)"] {
                start = first.expression
            } else {
                start = value
            }
            guard let member = immutable(start)?.as(MemberAccessExprSyntax.self),
                  member.base?.trimmedDescription == source.trimmedDescription else { return false }
            return origins.resolved(member.declName.baseName) == ["Swift", "String", "startIndex"]
        }

        private func isCount(_ expression: ExprSyntax) -> Bool {
            immutable(expression)?.is(IntegerLiteralExprSyntax.self) == true
        }

        private func immutable(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return origins.constants.value(of: expression, in: origins.path, arguments: origins.arguments,
                                           visited: &visited)
        }
    }
}
