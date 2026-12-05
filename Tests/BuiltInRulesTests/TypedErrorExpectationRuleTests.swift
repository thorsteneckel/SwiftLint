import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TypedErrorExpectationRuleTests {
    @Test
    func checksOnlyBroadUnusedExpectationsAgainstPublicConcreteContracts() throws {
        let config = try #require(makeConfig(nil, TypedErrorExpectationRule.identifier))
        let file = Example(code: """
            import Testing
            public enum Failure: Error { case invalid(Int) }
            public func parse(_ n: Int) throws(Failure) { throw .invalid(n) }
            public func openContract() throws {}
            func internalContract() throws(Failure) {}
            func test() {
                #expect(throws: (any Error).self) { try parse(42) }
                #expect(throws: Failure.self) { try parse(42) }
                #expect(throws: (any Error).self) { try openContract() }
                #expect(throws: (any Error).self) { try internalContract() }
                let observed = #expect(throws: (any Error).self) { try parse(42) }
                if case .invalid(let code) = observed as? Failure { #expect(code == 42) }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [7])
        #expect(findings.first?.reason.contains("Failure") == true)
    }

    #if os(macOS)
    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func xctestHandlersCanCheckTheExpectedCase() throws {
        let target = URL.cwd.appending(path: "Cases.swift")
        try """
            import XCTest
            public struct Failed: Error {}
            public struct Reader { public func read() throws(Failed) {} }
            struct Hidden { public func read() throws(Failed) {} }
            func test(_ reader: Reader, _ hidden: Hidden) {
                XCTAssertThrowsError(try reader.read())
                XCTAssertThrowsError(try reader.read()) { XCTAssertTrue($0 is Failed) }
                XCTAssertThrowsError(try hidden.read())
            }
            """.write(to: target, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: target))
        let sdk = URL(fileURLWithPath: sdkPath())
        let developer = sdk.deletingLastPathComponent().deletingLastPathComponent()
        let args = [
            "-sdk",
            sdk.filepath,
            "-F",
            developer.appending(path: "Library/Frameworks").filepath,
            "-I",
            developer.appending(path: "usr/lib").filepath,
            target.filepath,
        ]
        let findings = TypedErrorExpectationRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [6])
    }
    #endif
}
