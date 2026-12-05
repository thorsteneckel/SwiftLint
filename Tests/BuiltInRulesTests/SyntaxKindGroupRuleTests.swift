import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SyntaxKindGroupRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheExactCasesInTheReferencedCategory() throws {
        let path = URL.cwd.appending(path: "Visitor.swift")
        let code = """
            enum SyntaxKind { case identifierPattern, missingPattern, other }
            struct RawSyntax { let kind: SyntaxKind }
            protocol SyntaxProtocol { var raw: RawSyntax { get }; var _syntaxNode: Syntax { get } }
            struct Syntax: SyntaxProtocol {
                let raw: RawSyntax
                var _syntaxNode: Syntax { self }
                var kind: SyntaxKind { raw.kind }
                func `is`<T>(_ type: T.Type) -> Bool { false }
            }
            struct PatternSyntax {
                let _syntaxNode: Syntax
                init?(_ node: some SyntaxProtocol) {
                    switch node.raw.kind {
                    case .identifierPattern, .missingPattern: self._syntaxNode = node._syntaxNode
                    default: return nil
                    }
                }
            }
            func inspect(_ node: Syntax) {
                _ = [.identifierPattern, .missingPattern].contains(node.kind)
                _ = [.missingPattern].contains(node.kind)
                _ = [.other, .identifierPattern, .missingPattern].contains(node.kind)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "SwiftSyntax", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let rule = try SyntaxKindGroupRule(configuration: ["adopt_groups": ["PatternSyntax"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [20])
        #expect(SyntaxKindGroupRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
