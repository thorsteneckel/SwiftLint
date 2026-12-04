import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RedundantSyntaxNodeConversionRuleTests {
    @Test
    func erasingAndRecoveringAConcreteNodePreservesIdentityAndTrivia() throws {
        let tree = Parser.parse(source: " /* doc */ func read() {}")
        let function = try #require(tree.statements.first?.item.as(FunctionDeclSyntax.self))
        #expect(Syntax(function).as(FunctionDeclSyntax.self)?.id == function.id)
        #expect(DeclSyntax(function).cast(FunctionDeclSyntax.self).description == function.description)
        #expect(function._syntaxNode.as(FunctionDeclSyntax.self) == .some(function))
        #expect(function._syntaxNode.as(VariableDeclSyntax.self) == nil)
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheUnderlyingNodeAndRetainsOtherTargetTypes() throws {
        let path = URL.cwd.appending(path: "Visitor.swift")
        let code = """
            struct Syntax { func `as`<T>(_ type: T.Type) -> T? { nil } }
            struct FunctionDeclSyntax { let _syntaxNode: Syntax }
            struct VariableDeclSyntax {}
            func visit(_ node: FunctionDeclSyntax, _ child: Syntax) {
                _ = node._syntaxNode.as(FunctionDeclSyntax.self)
                _ = node._syntaxNode.as(VariableDeclSyntax.self)
                _ = child.as(FunctionDeclSyntax.self)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "SwiftSyntax", "-sdk", sdkPath(), path.filepath]
        let rule = RedundantSyntaxNodeConversionRule()
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [5])
        #expect(findings.first?.reason.contains("Optional.some(node)") == true)
    }
}
