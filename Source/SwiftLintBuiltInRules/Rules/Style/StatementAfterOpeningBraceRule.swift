import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct StatementAfterOpeningBraceRule: Rule {
    var configuration = StatementAfterOpeningBraceConfiguration()

    static let description = RuleDescription(
        identifier: "statement_after_opening_brace",
        name: "Statement After Opening Brace",
        description: "Begin the body of a checked block on a new line",
        rationale: """
            This optional style checks the first item of if, else, guard, loop, and function-like bodies against
            the line of their opening brace. Function-like bodies include functions, initializers, deinitializers,
            explicit accessors, and implicit getters. Empty blocks are allowed. Conditional, loop, function, and
            closure checks can be configured independently; closures are not checked by default. A compact guard
            with a single item is allowed by default. Set `allow_compact_functions` to allow a single-item function
            or initializer body when both braces are on the same line. Deinitializers and accessors remain checked.
            Valid Swift requires a guard's else body to exit its scope;
            this syntactic exception may also allow an invalid guard body while code is being edited.

            When closure checks are enabled, a compact single-item closure is allowed by default. A closure with a
            signature is checked against the line of its `in` keyword. Blocks with missing braces, a first item with
            syntax errors, or a compiler directive as their first item are skipped. The rule does not check do,
            catch, defer, or switch-case bodies. It can overlap with conditional_returns_on_newline;
            ignore_conditional_returns skips cases the latter rule reports with its default configuration. If that
            rule is disabled, skipped returns will not be reported by either rule; its `if_only` option also excludes
            guard returns. No automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "if condition {\n    work()\n}",
            "if condition { /* comment */\n    work()\n}",
            "if condition { /* comment\n continues */ work() }",
            "if condition { }",
            "if condition { /* comment */ }",
            "if condition {\n#if DEBUG\n    work()\n#endif\n}",
            "if condition { #if DEBUG\n    work()\n    #endif\n}",
            "if condition { #sourceLocation(file: \"example.swift\", line: 42)\n    work()\n    #sourceLocation()\n}",
            "if condition { #warning(\"notice\")\n    work()\n}",
            "if condition { #error(\"stop\")\n    work()\n}".asExample(excludeFromDocumentation: true),
            "guard condition else { return }",
            "guard condition else { throw error }",
            "guard condition else { fatalError() }",
            "let closure = { value in value + 1 }",
            "let closure = { work(); finish() }",
            "if condition { work() }".asExample(configuration: ["check_conditionals": false]),
            "for item in items { work(item) }".asExample(configuration: ["check_loops": false]),
            "func work() { action() }".asExample(configuration: ["check_functions": false]),
            "func work() { action() }".asExample(configuration: ["allow_compact_functions": true]),
            "struct S { init() { work() } }".asExample(configuration: ["allow_compact_functions": true]),
            "var value: Int { get { 1 } }".asExample(configuration: ["check_functions": false]),
            "guard condition else { return }".asExample(configuration: ["allow_compact_guard": true]),
            "let closure = { work() }".asExample(configuration: ["check_closures": true]),
            "let closure = { value in\n    work(value)\n}".asExample(configuration: [
                "check_closures": true,
                "allow_compact_closures": false,
            ]),
            "if condition { return }".asExample(configuration: ["ignore_conditional_returns": true]),
            "if condition { work(); return }".asExample(configuration: ["ignore_conditional_returns": true]),
            "guard condition else { return }".asExample(configuration: [
                "allow_compact_guard": false,
                "ignore_conditional_returns": true,
            ]),
            "if condition { work(".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "if condition { ↓work() }",
            "if condition { ↓#file\n}",
            "if condition { ↓#expect(condition)\n}".asExample(excludeFromDocumentation: true),
            "if condition { ↓work() } else { ↓finish() }",
            "if first { ↓work() } else if second { ↓finish() } else { ↓fallback() }",
            "let value = if condition { ↓1 } else { ↓2 }",
            "if condition,\n    another { ↓work() }",
            "if condition,\n    another { ↓return }".asExample(configuration: [
                "ignore_conditional_returns": true,
            ]),
            "if condition { /* comment */ ↓work() }",
            "if condition {\r\n    work()\r\n} else { ↓finish() }",
            "for item in items { ↓work(item) }",
            "while condition { ↓work() }",
            "repeat { ↓work() } while condition",
            "func work() { ↓action() }",
            "func work() { ↓action()\n}".asExample(configuration: ["allow_compact_functions": true]),
            "func work() { ↓action(); finish() }".asExample(configuration: ["allow_compact_functions": true]),
            "class S { deinit { ↓work() } }".asExample(configuration: ["allow_compact_functions": true]),
            "var value: Int { ↓1 }".asExample(configuration: ["allow_compact_functions": true]),
            "class S { init() { ↓work() }; deinit { ↓work() } }",
            "var value: Int { ↓1 }",
            "var value: Int { get { ↓1 } }",
            "guard condition else { ↓cleanup(); return }",
            "guard condition else { ↓return }".asExample(configuration: ["allow_compact_guard": false]),
            "let closure = { ↓work() }".asExample(configuration: [
                "check_closures": true,
                "allow_compact_closures": false,
            ]),
            "let closure = { value in ↓value + 1 }".asExample(configuration: [
                "check_closures": true,
                "allow_compact_closures": false,
            ]),
            "let closure = { value in ↓work(value); finish() }".asExample(configuration: ["check_closures": true]),
            "let closure = {\n    value in ↓work(value)\n}".asExample(configuration: ["check_closures": true]),
            "let emoji = \"😀\"; if condition { ↓work() }",
        ])
    )
}

private extension StatementAfterOpeningBraceRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CodeBlockSyntax) {
            guard shouldCheck(node) else { return }
            check(firstIn: node.statements, after: node.leftBrace, closing: node.rightBrace)
        }

        private func shouldCheck(_ node: CodeBlockSyntax) -> Bool {
            switch node.parent?.kind {
            case .ifExpr, .guardStmt:
                return shouldCheckConditional(node)
            case .forStmt, .whileStmt, .repeatStmt:
                guard configuration.checkLoops else { return false }
            case .functionDecl, .initializerDecl:
                guard configuration.checkFunctions, !isAllowedCompactFunction(node) else { return false }
            case .deinitializerDecl, .accessorDecl:
                guard configuration.checkFunctions else { return false }
            default:
                return false
            }
            return true
        }

        private func shouldCheckConditional(_ node: CodeBlockSyntax) -> Bool {
            guard configuration.checkConditionals, !isIgnoredConditionalReturn(node) else { return false }
            return node.parent?.kind != .guardStmt || !isAllowedCompactGuard(node)
        }

        override func visitPost(_ node: AccessorBlockSyntax) {
            guard configuration.checkFunctions, case let .getter(items) = node.accessors else { return }
            check(firstIn: items, after: node.leftBrace, closing: node.rightBrace)
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            guard configuration.checkClosures, node.leftBrace.presence == .present else { return }
            if configuration.allowCompactClosures, node.statements.count == 1,
               sameLine(node.leftBrace, node.rightBrace) {
                return
            }
            let anchor = node.signature?.inKeyword ?? node.leftBrace
            check(firstIn: node.statements, after: anchor, closing: node.rightBrace)
        }

        private func check(firstIn items: CodeBlockItemListSyntax, after anchor: TokenSyntax, closing: TokenSyntax) {
            guard anchor.presence == .present, closing.presence == .present,
                  let first = items.first, !first.hasError,
                  first.item.as(IfConfigDeclSyntax.self) == nil,
                  first.item.as(PoundSourceLocationSyntax.self) == nil,
                  let token = first.firstToken(viewMode: .sourceAccurate), token.presence == .present,
                  sameLine(anchor, token) else { return }
            if let directive = first.item.as(MacroExpansionExprSyntax.self), directive.moduleSelector == nil,
               ["warning", "error"].contains(directive.macroName.text) {
                return
            }
            violations.append(token.positionAfterSkippingLeadingTrivia)
        }

        private func isAllowedCompactFunction(_ node: CodeBlockSyntax) -> Bool {
            configuration.allowCompactFunctions && node.statements.count == 1 &&
                sameLine(node.leftBrace, node.rightBrace)
        }

        private func isAllowedCompactGuard(_ node: CodeBlockSyntax) -> Bool {
            configuration.allowCompactGuard && node.statements.count == 1 && sameLine(node.leftBrace, node.rightBrace)
        }

        private func isIgnoredConditionalReturn(_ node: CodeBlockSyntax) -> Bool {
            guard configuration.ignoreConditionalReturns,
                  let returnStmt = node.statements.last?.item.as(ReturnStmtSyntax.self) else { return false }
            if let parent = node.parent?.as(IfExprSyntax.self) {
                let keyword = parent.body.id == node.id ? parent.ifKeyword : parent.elseKeyword
                return keyword.map { sameLine($0, returnStmt.returnKeyword) } ?? false
            }
            if let parent = node.parent?.as(GuardStmtSyntax.self) {
                return sameLine(parent.guardKeyword, returnStmt.returnKeyword)
            }
            return false
        }

        private func sameLine(_ first: TokenSyntax, _ second: TokenSyntax) -> Bool {
            locationConverter.location(for: first.positionAfterSkippingLeadingTrivia).line ==
                locationConverter.location(for: second.positionAfterSkippingLeadingTrivia).line
        }
    }
}
