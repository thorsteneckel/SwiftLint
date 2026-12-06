import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SourceKitExpressionTypesTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func simultaneousRequestsForTheSameFileKeepTheirResults() throws {
        let sdk = sdkPath()
        for index in 0..<6 {
            let path = URL.cwd.appending(path: "ExpressionTypes\(index).swift")
            let source = """
                import Foundation
                struct User { let active: Bool; let verified: Bool }
                func check(_ input: User?) -> Bool { input?.active != true && input!.verified }
                let value = 42
                """
            try source.write(to: path, atomically: true, encoding: .utf8)
            let file = try #require(SwiftLintFile(path: path, isTestFile: true))
            let variable = try #require(file.syntaxTree.statements.last?.item.as(VariableDeclSyntax.self))
            let expression = try #require(variable.bindings.onlyElement?.initializer?.value)
            let arguments = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
            let results = [0, 1].parallelMap { _ in
                CurrentRule.$allowSourceKitRequestWithoutRule.withValue(true) {
                    let types = SourceKitExpressionTypes(file: path, compilerArguments: arguments)
                    return types[expression]
                }
            }
            #expect(results == ["Swift.Int", "Swift.Int"])
        }
    }
}
