import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SuppressedNumberSourceErrorRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheSourceAndTheRequestedErrorContract() throws {
        let path = URL.cwd.appending(path: "Numbers.swift")
        let code = """
            enum Trouble: Error { case unreadable }
            func load() throws -> String { throw Trouble.unreadable }
            func plain() -> String { "20" }
            func typed() throws(Trouble) -> String { throw .unreadable }
            func read() throws -> Int? { try? Int(try load()) }
            func readByte() throws -> UInt8? { return try? UInt8(load(), radix: 16) }
            func readTyped() throws(Trouble) -> Int? { try? Int(typed()) }
            func optional() -> Int? { try? Int(load()) }
            func combined() throws -> Int? { try? Int(load()) }
            func clean() throws -> Int? { Int(try load()) }
            func harmless() throws -> Int? { try? Int(plain()) }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let names = ["App.read()", "App.readByte()", "App.readTyped()", "App.optional()", "App.harmless()"]
        let rule = try SuppressedNumberSourceErrorRule(configuration: ["parser_functions": names])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5, 6, 7])
    }

    @Test
    func distinguishesLoaderFailureFromInvalidDigitsAndZero() throws {
        func parse(_ source: () throws -> String) throws -> Int? { Int(try source()) }
        enum ReadError: Error { case unreadable }
        #expect(throws: ReadError.unreadable) { try parse { throw ReadError.unreadable } }
        #expect(try parse { "invalid" } == nil)
        #expect(try parse { "0" } == 0)
    }
}
