import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct NamedSyntaxChildRuleTests {
    @Test
    func retrievesTheSameNodeIncludingMissingSyntax() throws {
        for source in ["func call() { f() }", "func call() { f(1) }", "func call() { f( }", "func call()"] {
            let tree = Parser.parse(source: source)
            let function = try #require(tree.statements.first?.item.as(FunctionDeclSyntax.self))
            let children = function.children(viewMode: .all)
            #expect(children.first { $0.is(FunctionSignatureSyntax.self) }?.id == function.signature.id)
            #expect(children.first { $0.is(CodeBlockSyntax.self) }?.id == function.body?.id)
            let statements = tree.children(viewMode: .all).first { $0.is(CodeBlockItemListSyntax.self) }
            #expect(statements?.id == tree.statements.id)
        }
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheNamedGetterInTheClientsModule() throws {
        let path = URL.cwd.appending(path: "Visitor.swift")
        let code = """
            enum SyntaxTreeViewMode { case all, sourceAccurate }
            struct Syntax {
                init<T>(_ value: T) {}
                func `is`<T>(_ type: T.Type) -> Bool { false }
            }
            struct Children: Sequence {
                func makeIterator() -> [Syntax].Iterator { [].makeIterator() }
            }
            struct FunctionSignatureSyntax {}
            struct FunctionDeclSyntax {
                let signature: FunctionSignatureSyntax
                func children(viewMode: SyntaxTreeViewMode) -> Children { Children() }
            }
            func inspect(_ node: FunctionDeclSyntax) {
                _ = node.children(viewMode: .all).first { $0.is(FunctionSignatureSyntax.self) }
                _ = node.children(viewMode: .sourceAccurate).first { $0.is(FunctionSignatureSyntax.self) }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "SwiftSyntax", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let rule = NamedSyntaxChildRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [15])
    }
}
