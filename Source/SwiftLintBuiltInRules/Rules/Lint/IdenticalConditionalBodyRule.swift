import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct IdenticalConditionalBodyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "identical_conditional_body",
        name: "Identical Conditional Body",
        description: "Review identical bodies of adjacent conditional branches",
        rationale: """
            Adjacent switch alternatives can share a body when their patterns bind the same names with
            the same types and mutability. Keep each pattern and its where clause in its original order.
            This advisory also checks neighboring if/else-if branches and a final else. It compares the
            syntax and compiler-resolved references in both bodies, accounting for case-local bindings.

            Preserve comments and any work performed while evaluating the conditions. Default cases,
            fallthrough, compiler directives and macro expansions require separate review. An explicit
            else that returns the same Boolean literal is covered by `identical_boolean_return_branches`.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func score(_ index: Int) -> Int { switch index { case 0: return 1; default: return 2 } }",
            "func choose(_ value: Int?) -> Int { if let value { return value } else { return 0 } }",
        ]),
        triggeringExamples: #examples([
            """
            enum Mode { case left(Int), right(Int) }
            func score(_ mode: Mode) -> Int {
                switch mode {
                case let .left(value): return value
                ↓case let .right(value): return value
                }
            }
            """,
            "func score(_ flag: Bool) -> Int { if flag { return 1 } ↓else { return 1 } }",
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
        let symbols = BranchSymbols(path: path, arguments: compilerArguments)
        return visitor.pairs.compactMap { first, second in
            guard first.matches(second, symbols: symbols) else { return nil }
            let location = Location(file: file, position: second.keyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private final class Visitor: SyntaxVisitor {
        var pairs = [(ConditionalBranch, ConditionalBranch)]()

        override func visitPost(_ node: SwitchExprSyntax) {
            var previous: ConditionalBranch?
            for element in node.cases {
                let current = element.as(SwitchCaseSyntax.self).flatMap(ConditionalBranch.init)
                if let previous, let current {
                    pairs.append((previous, current))
                }
                previous = current
            }
        }

        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, let keyword = node.elseKeyword, let body = node.elseBody else { return }
            let first = ConditionalBranch(node)
            if let alternative = body.as(IfExprSyntax.self) {
                pairs.append((first, ConditionalBranch(alternative)))
            } else if let block = body.as(CodeBlockSyntax.self) {
                let last = ConditionalBranch(keyword: keyword, statements: block.statements, patterns: [])
                if !first.isSimpleBooleanReturn || !last.isSimpleBooleanReturn {
                    pairs.append((first, last))
                }
            }
        }
    }
}

private struct ConditionalBranch {
    let keyword: TokenSyntax
    let statements: CodeBlockItemListSyntax
    let patterns: [Syntax]

    init(keyword: TokenSyntax, statements: CodeBlockItemListSyntax, patterns: [Syntax]) {
        self.keyword = keyword
        self.statements = statements
        self.patterns = patterns
    }

    init?(_ branch: SwitchCaseSyntax) {
        guard !branch.hasError, branch.attribute == nil, let label = branch.label.as(SwitchCaseLabelSyntax.self)
        else { return nil }
        self.init(keyword: label.caseKeyword, statements: branch.statements, patterns: label.caseItems.map {
            Syntax($0.pattern)
        })
    }

    init(_ branch: IfExprSyntax) {
        self.init(keyword: branch.ifKeyword, statements: branch.body.statements, patterns: [Syntax(branch.conditions)])
    }

    var isSimpleBooleanReturn: Bool {
        statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression?.is(BooleanLiteralExprSyntax.self) == true
    }

    func matches(_ other: Self, symbols: BranchSymbols) -> Bool {
        guard !statements.isEmpty, !statements.hasError, !other.statements.hasError,
              Self.sameStructure(Syntax(statements), Syntax(other.statements)),
              let first = symbols.bindings(in: patterns), let second = symbols.bindings(in: other.patterns),
              Set(first.values) == Set(second.values) else { return false }
        let lhs = Self.significantTokens(in: statements)
        let rhs = Self.significantTokens(in: other.statements)
        return symbols.references(in: lhs, bindings: first).map { left in
            symbols.references(in: rhs, bindings: second) == left
        } == true
    }

    private static func sameStructure(_ first: Syntax, _ second: Syntax) -> Bool {
        guard first.kind == second.kind else { return false }
        if let one = first.as(TokenSyntax.self), let two = second.as(TokenSyntax.self) {
            switch one.tokenKind {
            case .pound, .poundIf, .poundSourceLocation, .keyword(.fallthrough): return false
            default: return one.tokenKind == two.tokenKind
            }
        }
        func children(_ node: Syntax) -> [Syntax] {
            node.children(viewMode: .sourceAccurate).filter {
                !node.is(CodeBlockItemSyntax.self) || $0.as(TokenSyntax.self)?.tokenKind != .semicolon
            }
        }
        let lhs = children(first)
        let rhs = children(second)
        return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy(sameStructure)
    }

    private static func significantTokens(in body: CodeBlockItemListSyntax) -> [TokenSyntax] {
        body.tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .semicolon }
    }
}

private final class BranchSymbols {
    let path: URL
    let arguments: [String]

    init(path: URL, arguments: [String]) {
        self.path = path
        self.arguments = arguments
    }

    private func cursor(at token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }

    func bindings(in patterns: [Syntax]) -> [String: String]? {
        var bindings = [String: String]()
        var expected: Set<String>?
        for pattern in patterns {
            var names = Set<String>()
            let identifiers = pattern.tokens(viewMode: .sourceAccurate).filter {
                $0.parent?.is(IdentifierPatternSyntax.self) == true
            }
            for token in identifiers {
                guard let info = cursor(at: token), info["key.kind"] as? String == "source.lang.swift.decl.var.local",
                      let usr = info["key.usr"] as? String, let type = info["key.fully_annotated_decl"] as? String,
                      type.contains("<decl.var.type>"), names.insert(type).inserted else { return nil }
                bindings[usr] = type
            }
            if let expected, expected != names {
                return nil
            }
            expected = names
        }
        return bindings
    }

    func references(in tokens: [TokenSyntax], bindings: [String: String]) -> [String]? {
        let positions = Dictionary(uniqueKeysWithValues: tokens.enumerated().map {
            ($0.element.positionAfterSkippingLeadingTrivia.utf8Offset, $0.offset)
        })
        var references = [String]()
        for token in tokens {
            switch token.tokenKind {
            case .identifier, .binaryOperator, .prefixOperator, .postfixOperator, .dollarIdentifier: break
            default: continue
            }
            guard let info = cursor(at: token), let usr = info["key.usr"] as? String else { return nil }
            if let binding = bindings[usr] {
                references.append(binding)
            } else if path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                      let offset = info["key.offset"] as? Int64,
                      let local = positions[Int(offset)] {
                references.append("local:\(local)")
            } else {
                references.append(usr)
            }
        }
        return references
    }
}
