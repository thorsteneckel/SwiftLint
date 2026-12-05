@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LocalTypedClosureBindingRuleTests {
    @Test(arguments: [
        "func f() { let transform = { (x: Int) -> Int in x + 1 } }",
        "func f() { let combine = { (x: Int, y: Int) -> Int in x + y } }",
        "struct S { init() { let value = { (x: Int) -> Int in x } } }",
        "let outer = { let transform = { (x: Int) -> Int in x + 1 } }",
    ])
    func reportsSelectedLocalBindings(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = LocalTypedClosureBindingRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
    }

    @Test(arguments: [
        "class S { deinit { let transform = { (x: Int) -> Int in x } } }",
        "struct S { var value: Int { get { let transform = { (x: Int) -> Int in x }; return transform(1) } } }",
    ])
    func reportsInDeinitializersAndAccessors(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LocalTypedClosureBindingRule().validate(file: file).count == 1)
    }

    private func parameterAndFile(_ source: String) throws -> (ClosureParameterSyntax, SwiftLintFile) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let function = try #require(file.syntaxTree.statements.first?.item.as(FunctionDeclSyntax.self))
        let declaration = try #require(function.body?.statements.onlyElement?.item.as(VariableDeclSyntax.self))
        let binding = try #require(declaration.bindings.onlyElement)
        let closure = try #require(binding.initializer?.value.as(ClosureExprSyntax.self))
        let clause = try #require(closure.signature?.parameterClause?.as(ClosureParameterClauseSyntax.self))
        return (try #require(clause.parameters.onlyElement), file)
    }

    @Test
    func skipsAParameterAttribute() throws {
        let source = "func f() { let transform = { (@Example x: Int) -> Int in x } }"
        let (parameter, file) = try parameterAndFile(source)
        #expect(!parameter.attributes.isEmpty)
        #expect(LocalTypedClosureBindingRule().validate(file: file).isEmpty)
    }

    @Test
    func skipsAVariadicParameter() throws {
        let source = "func f() { let transform = { (x: Int...) -> Int in x.count } }"
        let (parameter, file) = try parameterAndFile(source)
        #expect(parameter.ellipsis != nil)
        #expect(LocalTypedClosureBindingRule().validate(file: file).isEmpty)
    }

    @Test(arguments: [
        "let transform = { (x: Int) -> Int in x + 1 }",
        "struct S { let transform = { (x: Int) -> Int in x + 1 } }",
        "func f() { var transform = { (x: Int) -> Int in x + 1 } }",
        "func f() { let a = { (x: Int) -> Int in x }, b = 1 }",
        "func f() { let transform: (Int) -> Int = { (x: Int) -> Int in x } }",
        "func f() { let transform = { [value] (x: Int) -> Int in x + value } }",
        "func f() { let transform = { @Sendable (x: Int) -> Int in x } }",
        "func f() { let transform = { (x: Int) async -> Int in x } }",
        "func f() { let transform = { (x: Int) throws -> Int in x } }",
        "func f() { let transform = { (x: Int) in x } }",
        "func f() { let transform = { x -> Int in x } }",
        "func f() { let transform = { () -> Int in 1 } }",
        "func f() { let value = { (x: Int) -> Int in x }(1) }",
        "@MainActor func f() { let transform = { (x: Int) -> Int in x } }",
        "func f() { #example({ let transform = { (x: Int) -> Int in x } }) }",
        "func f() { let transform = { (x: Int) -> Int in #example(x) } }",
        "func f() {\n#if DEBUG\nlet transform = { (x: Int) -> Int in x }\n#endif\n}",
        "func f() { let transform = { (x: Int) -> Int in x ",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(LocalTypedClosureBindingRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "func f(_ offset: Int) { let g = { (x: Int) -> Int in x + offset }; print(g(1)) }",
        "func f() { let g = { (x: Int) -> Int in x + 1 }; [1].map(g) }",
        "func f() -> (Int) -> Int { let g = { (x: Int) -> Int in x + 1 }; return g }",
        "func f() { let g = { (x: Int) -> Int in x + 1 }; let callbacks = [g]; print(callbacks) }",
        "func f() { let g = { (x: Int) -> Int in x + 1 }; let call = { g(1) }; print(call()) }",
        "func f() { let g = { (x: Int) -> Int in x + 1 }; let call = { [g] in g(1) }; print(call()) }",
        "func f(_ x: Int?) { let g = { (y: Int) -> Int in if let x { return x }; return y }; print(g(1)) }",
        "struct S { var offset: Int; func f() { let g = { (x: Int) -> Int in self.offset + x }; print(g(1)) } }",
    ])
    func skipsCapturedValuesAndCallbackUses(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LocalTypedClosureBindingRule().validate(file: file).isEmpty)
    }

    @Test
    func distinguishesShadowedBindingsAndParameterNames() {
        let source = """
            func f(_ x: Int) {
                let g = { (x: Int) -> Int in let next = x + 1; return next }
                do {
                    let g = { (x: Int) -> Int in x * 2 }
                    _ = [1].map(g)
                }
                print(g(x))
            }
            """
        let file = SwiftLintFile(contents: source)
        #expect(LocalTypedClosureBindingRule().validate(file: file).compactMap(\.location.line) == [2])
    }

    @Test
    func separateConditionalBlockDoesNotSuppressAnEligibleBinding() {
        let source = """
        func f() {
        #if DEBUG
            trace()
        #endif
            let transform = { (x: Int) -> Int in x + 1 }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = LocalTypedClosureBindingRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 5)
    }

    @Test
    func skipsSourceLocationDirectiveInsideClosure() {
        let source = """
        func f() {
            let transform = { (x: Int) -> Int in
        #sourceLocation(file: "generated.swift", line: 42)
                x
        #sourceLocation()
            }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LocalTypedClosureBindingRule().validate(file: file).isEmpty)
    }

    @Test
    func siblingSourceLocationDirectiveDoesNotSuppressAnEligibleBinding() {
        let source = """
        func f() {
        #sourceLocation(file: "generated.swift", line: 42)
            let transform = { (x: Int) -> Int in x }
        #sourceLocation()
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LocalTypedClosureBindingRule().validate(file: file).count == 1)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nfunc f() { let emoji = \"😀\"; " +
            "let transform = { (x: Int) -> Int in x } }\r\n"
        let result = LocalTypedClosureBindingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 34)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try LocalTypedClosureBindingRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() { let transform = { (x: Int) -> Int in x } }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: LocalTypedClosureBindingRule.identifier)) {
            try LocalTypedClosureBindingRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { let transform = { (x: Int) -> Int in x } }
        // swiftlint:disable local_typed_closure_binding
        func disabled() { let transform = { (x: Int) -> Int in x } }
        // swiftlint:enable local_typed_closure_binding
        func last() { let transform = { (x: Int) -> Int in x } }
        """
        let config = try #require(makeConfig(nil, LocalTypedClosureBindingRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
