import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct IdenticalConditionalBodyRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func comparesBindingTypesAndResolvedDeclarations() throws {
        let path = URL.cwd.appending(path: "Branches.swift")
        let code = """
            enum Mode { case left(Int), right(Int), text(String) }
            func inspect(_ value: Int) {}
            func inspect(_ value: String) {}
            func run(_ mode: Mode) {
                switch mode {
                case let .left(value): inspect(value)
                case .right(let value): inspect(value)
                case let .text(value): inspect(value)
                }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let violations = IdenticalConditionalBodyRule().validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [7])
    }
}
