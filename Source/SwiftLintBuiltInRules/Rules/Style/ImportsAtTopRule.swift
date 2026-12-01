import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ImportsAtTopRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "imports_at_top",
        name: "Imports at Top",
        description: "Imports should precede other file-level declarations and statements",
        rationale: """
            Imports can appear after other declarations in Swift, but a project may prefer to keep them in an import
            section at the start of the file. This rule checks file-level imports, including imports inside conditional
            compilation blocks. It leaves attributes and access modifiers attached to each import and does not sort
            them.

            Each #if, #elseif, and #else branch is checked independently. An import is reported when a preceding
            declaration or statement can occur on a syntactic path to that import, including after a conditional
            block with an implicit empty branch. Identical conditions and their logical negations are correlated.
            Recognized, distinct os and arch predicates are mutually exclusive within their respective groups.
            Recognized swift and compiler version comparisons are checked as separate ranges. Other relations
            between predicates are not evaluated and may cause reports for paths that cannot occur in a real build.
            Complex conditions exceeding the analysis limit are treated as potentially reachable.

            Comments and compiler directives such as #sourceLocation, #warning, and #error do not end the import
            section. Other macro invocations may expand into declarations or expressions and end the import section.
            Items containing syntax errors are skipped. This rule does not provide automatic correction.
            """,
        kind: .style,
        nonTriggeringExamples: ImportsAtTopRuleExamples.nonTriggeringExamples,
        triggeringExamples: ImportsAtTopRuleExamples.triggeringExamples
    )
}

private extension ImportsAtTopRule {
    indirect enum Condition: Hashable {
        case literal(Bool)
        case unknown
        case atom(String)
        case not(Self)
        case both(Self, Self)
        case either(Self, Self)

        static func conjunction(_ left: Self, _ right: Self) -> Self {
            if case let .literal(value) = left {
                return value ? right : left
            }
            if case let .literal(value) = right {
                return value ? left : right
            }
            return .both(left, right)
        }

        static func disjunction(_ left: Self, _ right: Self) -> Self {
            if case let .literal(value) = left {
                return value ? left : right
            }
            if case let .literal(value) = right {
                return value ? right : left
            }
            return .either(left, right)
        }

        var negated: Self {
            switch self {
            case let .literal(value): .literal(!value)
            case .unknown: .unknown
            case let .not(condition): condition
            default: .not(self)
            }
        }
    }

    enum Truth {
        case satisfied
        case unsatisfied
        case unknown

        var negated: Self {
            switch self {
            case .satisfied: .unsatisfied
            case .unsatisfied: .satisfied
            case .unknown: .unknown
            }
        }
    }

    struct Version: Comparable {
        let components: [UInt64]

        static func < (left: Self, right: Self) -> Bool {
            for index in 0..<max(left.components.count, right.components.count) {
                let leftPart = index < left.components.count ? left.components[index] : 0
                let rightPart = index < right.components.count ? right.components[index] : 0
                if leftPart != rightPart {
                    return leftPart < rightPart
                }
            }
            return false
        }
    }

    struct VersionRange {
        var lower: Version?
        var upper: Version?

        var isEmpty: Bool {
            guard let lower, let upper else { return false }
            return !(lower < upper)
        }

        mutating func add(_ version: Version, lowerBound: Bool) {
            if lowerBound {
                if lower.map({ $0 < version }) ?? true {
                    lower = version
                }
            } else if upper.map({ version < $0 }) ?? true {
                upper = version
            }
        }
    }

    struct VersionPredicate {
        let group: String
        let version: Version
        let lowerWhenTrue: Bool
    }

    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var seenPaths: [Condition] = []
        private var uniquePaths = Set<Condition>()
        private var pathLimitExceeded = false

        override func visitPost(_ node: SourceFileSyntax) {
            check(node.statements, reachableWhen: .literal(true))
        }

        private func check(_ statements: CodeBlockItemListSyntax, reachableWhen path: Condition) {
            if case .literal(false) = path {
                return
            }
            for statement in statements where !statement.hasError {
                if let conditional = statement.item.as(IfConfigDeclSyntax.self) {
                    check(conditional, reachableWhen: path)
                } else if let importDecl = statement.item.as(ImportDeclSyntax.self) {
                    if importMayFollowDeclaration(reachableWhen: path) {
                        violations.append(importDecl.importKeyword.positionAfterSkippingLeadingTrivia)
                    }
                } else if !isDirective(statement) {
                    remember(path)
                }
            }
        }

        private func check(_ conditional: IfConfigDeclSyntax, reachableWhen path: Condition) {
            var remainingPath = path
            for clause in conditional.clauses {
                let branchPath: Condition
                if let expression = clause.condition {
                    let condition = bounded(parseCondition(expression))
                    branchPath = bounded(.conjunction(remainingPath, condition))
                    remainingPath = bounded(.conjunction(remainingPath, condition.negated))
                } else {
                    branchPath = remainingPath
                    remainingPath = .literal(false)
                }
                if let items = clause.elements?.as(CodeBlockItemListSyntax.self) {
                    check(items, reachableWhen: branchPath)
                }
            }
        }

        private func isDirective(_ statement: CodeBlockItemSyntax) -> Bool {
            if statement.item.as(PoundSourceLocationSyntax.self) != nil {
                return true
            }
            guard let macro = statement.item.as(MacroExpansionExprSyntax.self), macro.moduleSelector == nil else {
                return false
            }
            return ["warning", "error"].contains(macro.macroName.text)
        }

        private func remember(_ path: Condition) {
            guard !uniquePaths.contains(path) else { return }
            guard seenPaths.count < 256 else {
                pathLimitExceeded = true
                return
            }
            uniquePaths.insert(path)
            seenPaths.append(path)
        }

        private func importMayFollowDeclaration(reachableWhen path: Condition) -> Bool {
            var budget = 50_000
            for seen in seenPaths where mayBeTrue(.conjunction(seen, path), budget: &budget) {
                return true
            }
            return pathLimitExceeded
        }

        private func parseCondition(_ expression: ExprSyntax, depth: Int = 0) -> Condition {
            guard depth < 128 else { return atom(expression) }
            if let literal = expression.as(BooleanLiteralExprSyntax.self) {
                return .literal(literal.literal.text == "true")
            }
            if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!" {
                return parseCondition(prefix.expression, depth: depth + 1).negated
            }
            if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
               let element = tuple.elements.first, element.label == nil, element.trailingComma == nil {
                return parseCondition(element.expression, depth: depth + 1)
            }
            guard let sequence = expression.as(SequenceExprSyntax.self) else { return atom(expression) }
            return parseSequence(sequence, depth: depth + 1)
        }

        private func parseSequence(_ sequence: SequenceExprSyntax, depth: Int) -> Condition {
            let elements = Array(sequence.elements)
            guard !elements.isEmpty, elements.count % 2 == 1 else { return atom(ExprSyntax(sequence)) }
            var disjunction: Condition = .literal(false)
            var conjunction = parseCondition(elements[0], depth: depth)
            for index in stride(from: 1, to: elements.count, by: 2) {
                guard let operation = elements[index].as(BinaryOperatorExprSyntax.self) else {
                    return atom(ExprSyntax(sequence))
                }
                let next = parseCondition(elements[index + 1], depth: depth)
                switch operation.operator.text {
                case "&&": conjunction = .conjunction(conjunction, next)
                case "||":
                    disjunction = .disjunction(disjunction, conjunction)
                    conjunction = next
                default: return atom(ExprSyntax(sequence))
                }
            }
            return .disjunction(disjunction, conjunction)
        }

        private func atom(_ expression: ExprSyntax) -> Condition {
            .atom(expression.tokens(viewMode: .sourceAccurate).map(\.text).joined(separator: "\u{1F}"))
        }

        private func bounded(_ condition: Condition) -> Condition {
            var budget = 50_000
            var atoms = Set<String>()
            return collectAtoms(condition, into: &atoms, budget: &budget) ? condition : .unknown
        }

        private func mayBeTrue(_ condition: Condition, budget: inout Int) -> Bool {
            var atoms = Set<String>()
            guard collectAtoms(condition, into: &atoms, budget: &budget), atoms.count <= 16 else { return true }
            var assignments: [String: Bool] = [:]
            return search(condition, atoms: atoms.sorted(), assignments: &assignments, budget: &budget)
        }

        private func collectAtoms(
            _ condition: Condition,
            into atoms: inout Set<String>,
            budget: inout Int,
            depth: Int = 0
        ) -> Bool {
            guard budget > 0, depth < 256 else { return false }
            budget -= 1
            switch condition {
            case .literal, .unknown: return true
            case let .atom(name):
                atoms.insert(name)
                return true
            case let .not(inner): return collectAtoms(inner, into: &atoms, budget: &budget, depth: depth + 1)
            case let .both(left, right), let .either(left, right):
                return collectAtoms(left, into: &atoms, budget: &budget, depth: depth + 1) &&
                    collectAtoms(right, into: &atoms, budget: &budget, depth: depth + 1)
            }
        }

        private func search(
            _ condition: Condition,
            atoms: [String],
            assignments: inout [String: Bool],
            budget: inout Int
        ) -> Bool {
            guard budget > 0 else { return true }
            switch evaluate(condition, assignments: assignments, budget: &budget) {
            case .satisfied: return true
            case .unsatisfied: return false
            case .unknown: break
            }
            guard budget > 0, let atom = atoms.first(where: { assignments[$0] == nil }) else { return true }
            for value in [false, true] {
                assignments[atom] = value
                if assignmentsArePossible(assignments, budget: &budget),
                   search(condition, atoms: atoms, assignments: &assignments, budget: &budget) {
                    return true
                }
            }
            assignments.removeValue(forKey: atom)
            return false
        }

        private func assignmentsArePossible(_ assignments: [String: Bool], budget: inout Int) -> Bool {
            var selectedGroups = Set<String>()
            var versions: [String: VersionRange] = [:]
            for (atom, value) in assignments {
                guard budget > 0 else { return true }
                budget -= 1
                if value, let group = exclusiveGroup(atom), !selectedGroups.insert(group).inserted {
                    return false
                }
                if let predicate = versionPredicate(atom) {
                    var range = versions[predicate.group, default: VersionRange()]
                    range.add(predicate.version, lowerBound: predicate.lowerWhenTrue == value)
                    guard !range.isEmpty else { return false }
                    versions[predicate.group] = range
                }
            }
            return true
        }

        private func exclusiveGroup(_ atom: String) -> String? {
            let parts = atom.split(separator: "\u{1F}").map(String.init)
            guard parts.count == 4, parts[1] == "(", parts[3] == ")" else { return nil }
            switch parts[0] {
            case "os" where ["macOS", "iOS", "watchOS", "tvOS", "visionOS", "Linux", "Windows"].contains(parts[2]):
                return "os"
            case "arch" where ["i386", "x86_64", "arm", "arm64"].contains(parts[2]):
                return "arch"
            default:
                return nil
            }
        }

        private func versionPredicate(_ atom: String) -> VersionPredicate? {
            let parts = atom.split(separator: "\u{1F}").map(String.init)
            guard parts.count >= 5, ["swift", "compiler"].contains(parts[0]),
                  parts[1] == "(", [">=", "<"].contains(parts[2]), parts.last == ")" else { return nil }
            let versionText = parts.dropFirst(3).dropLast().joined()
            let numbers = versionText.split(separator: ".", omittingEmptySubsequences: false)
            guard !numbers.isEmpty, numbers.count <= 16 else { return nil }
            var components: [UInt64] = []
            for number in numbers {
                guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let value = UInt64(number) else { return nil }
                components.append(value)
            }
            while components.count > 1, components.last == 0 {
                components.removeLast()
            }
            return VersionPredicate(group: parts[0], version: Version(components: components),
                                    lowerWhenTrue: parts[2] == ">=")
        }

        private func evaluate(_ condition: Condition, assignments: [String: Bool], budget: inout Int) -> Truth {
            guard budget > 0 else { return .unknown }
            budget -= 1
            switch condition {
            case let .literal(value): return value ? .satisfied : .unsatisfied
            case .unknown: return .unknown
            case let .atom(name):
                guard let value = assignments[name] else { return .unknown }
                return value ? .satisfied : .unsatisfied
            case let .not(inner):
                return evaluate(inner, assignments: assignments, budget: &budget).negated
            case let .both(left, right):
                let first = evaluate(left, assignments: assignments, budget: &budget)
                if first == .unsatisfied {
                    return .unsatisfied
                }
                let second = evaluate(right, assignments: assignments, budget: &budget)
                return conjunctionResult(first, second)
            case let .either(left, right):
                let first = evaluate(left, assignments: assignments, budget: &budget)
                if first == .satisfied {
                    return .satisfied
                }
                let second = evaluate(right, assignments: assignments, budget: &budget)
                return disjunctionResult(first, second)
            }
        }

        private func conjunctionResult(_ first: Truth, _ second: Truth) -> Truth {
            if first == .unsatisfied || second == .unsatisfied {
                return .unsatisfied
            }
            return first == .satisfied && second == .satisfied ? .satisfied : .unknown
        }

        private func disjunctionResult(_ first: Truth, _ second: Truth) -> Truth {
            if first == .satisfied || second == .satisfied {
                return .satisfied
            }
            return first == .unsatisfied && second == .unsatisfied ? .unsatisfied : .unknown
        }
    }
}
