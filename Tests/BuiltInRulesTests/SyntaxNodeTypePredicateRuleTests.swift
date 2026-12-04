import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SyntaxNodeTypePredicateRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheAlternativeAndRetainsOtherModulesAndBindings() throws {
        let path = URL.cwd.appending(path: "Predicate.swift")
        let code = """
            enum SyntaxKind { case functionCallExpr, token }
            struct FunctionCallExprSyntax {}
            struct Syntax {
                var kind: SyntaxKind { .token }
                func `as`<T>(_ type: T.Type) -> T? { nil }
                func `is`<T>(_ type: T.Type) -> Bool { false }
            }
            func inspect(_ node: Syntax) {
                _ = node.kind == .functionCallExpr
                _ = node.as(FunctionCallExprSyntax.self) == nil
                if let typed = node.as(FunctionCallExprSyntax.self) { _ = typed }
                switch node.kind { case .functionCallExpr, .token: break }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "SwiftSyntax", "-sdk", sdkPath(), path.filepath]
        let rule = SyntaxNodeTypePredicateRule()
        let violations = rule.validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [9, 10])
        #expect(violations.map(\.reason) == [
            "Test the node with node.is(SwiftSyntax.FunctionCallExprSyntax.self)",
            "Test the node with !node.is(SwiftSyntax.FunctionCallExprSyntax.self)",
        ])
        let app = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        #expect(rule.validate(file: file, compilerArguments: app).isEmpty)
    }
}
