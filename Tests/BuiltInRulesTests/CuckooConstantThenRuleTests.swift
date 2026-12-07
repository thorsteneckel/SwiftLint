import SwiftLintCore
import SwiftParser
import SwiftSyntax
import Testing

@testable import SwiftLintBuiltInRules

struct CuckooConstantThenRuleTests {
    @Test(arguments: ["stub.then { _ in 42 }", "stub.then { _ in return 42 }.thenReturn(2)"])
    func findsExplicitStandardIntegerCandidate(source: String) throws {
        let visitor = CuckooConstantThenVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        let candidate = try #require(visitor.candidates.first)
        #expect(visitor.candidates.count == 1)
        #expect(candidate.integer == "42")
    }

    @Test(arguments: [
        "stub.then { value in value + 1 }",
        "stub.then { _ in captured }",
        "stub.then { _ in Widget() }",
        "stub.then { _ in 42 as Swift.Int }",
        "stub.then { _ in try makeValue() }",
        "stub.then { _ in log(); return 42 as Swift.Int }",
        "stub.then { _ in 42 as Custom.Int }",
        "stub.then { _ in makeValue() as Swift.Int }",
        "stub.then { [value = sideEffect()] _ in 42 as Swift.Int }",
        "stub.then { (_) -> SideEffectfulIntegerLiteral in 42 }",
        "stubs[0].then { _ in 42 }",
        "(first + second).then { _ in 42 }",
    ])
    func skipsUnprovenExpressions(source: String) {
        let visitor = CuckooConstantThenVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.isEmpty)
    }

    @Test
    func rejectsOperatorReceiverInBothSyntaxTrees() throws {
        let source = "(first + second).then { _ in 42 }"
        let file = SwiftLintFile(contents: source)
        for tree in [Parser.parse(source: source), try #require(file.foldedSyntaxTree)] {
            let visitor = CuckooConstantThenVisitor(viewMode: .sourceAccurate)
            visitor.walk(tree)
            #expect(visitor.candidates.isEmpty)
        }
    }

    @Test
    func requiresConcreteStandardIntOutput() {
        #expect(CuckooConstantThenRule.isConcreteIntStub("ProtocolStubFunction<(Int, String), Int>"))
        #expect(CuckooConstantThenRule.isConcreteIntStub("Cuckoo.ClassStubFunction<Void, Swift.Int>"))
        #expect(CuckooConstantThenRule.isConcreteIntStub("ProtocolStubFunction<(Int) -> String, Int>"))
        #expect(!CuckooConstantThenRule.isConcreteIntStub("ProtocolStubFunction<Int, Any>"))
        #expect(!CuckooConstantThenRule.isConcreteIntStub("ProtocolStubFunction<Int, SideEffectfulIntegerLiteral>"))
        #expect(!CuckooConstantThenRule.isConcreteIntStub("Other<Int, Int>"))
    }
}
