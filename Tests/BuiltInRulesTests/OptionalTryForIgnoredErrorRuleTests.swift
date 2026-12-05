import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OptionalTryForIgnoredErrorRuleTests {
    @Test
    func checksACompleteTypedErrorDomainAndConfiguredIntent() throws {
        let config = try #require(makeConfig([
            "intent_comments": ["best effort", "bewusst ignoriert"],
            "severity": "error",
        ], "optional_try_for_ignored_error"))
        let source = """
            enum CacheMiss: Error { case absent, expired }
            typealias Empty = Void
            struct Cache { func refresh(_ id: Int) throws(CacheMiss) -> Empty {} }
            func work() throws(CacheMiss) {}
            func update(_ cache: Cache, _ id: Int) {
                do { try cache.refresh(id) } catch { /* best effort */ }
                do { try work() } catch {
                    // bewusst ignoriert
                }
                do { try work() } catch {}
                do { try work() } catch { /* report this */ }
            }
            """
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [6, 7])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    #if os(macOS)
        @Test(.enabled(if: !Request.disableSourceKit), .temporaryDirectory, .sourceKitRequestsWithoutRule)
        func followsOnlyCompilerInputsThroughDirectoryAliases() throws {
            let directory = URL.cwd.appendingPathComponent("real", isDirectory: true)
            let alias = URL.cwd.appendingPathComponent("alias", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
            let library = directory.appendingPathComponent("Library.swift")
            let client = directory.appendingPathComponent("Client.swift")
            try "enum Miss: Error { case absent }\nfunc work() throws(Miss) {}\n".write(
                to: library, atomically: true, encoding: .utf8
            )
            try "func update() {\n    do { try work() } catch { /* best effort */ }\n}\n".write(
                to: client, atomically: true, encoding: .utf8
            )
            let aliasClient = alias.appendingPathComponent("Client.swift")
            let aliasLibrary = alias.appendingPathComponent("Library.swift")
            let file = try #require(SwiftLintFile(path: aliasClient, isTestFile: true))
            let rule = try OptionalTryForIgnoredErrorRule(configuration: ["intent_comments": ["best effort"]])
            let common = ["-module-name", "Fixture", "-sdk", sdkPath()]
            let included = common + [aliasClient.filepath, aliasLibrary.filepath]
            #expect(rule.validate(file: file, compilerArguments: included).compactMap(\.location.line) == [2])
            let excluded = common + [aliasClient.filepath]
            #expect(rule.validate(file: file, compilerArguments: excluded).isEmpty)
        }
    #endif

    @Test
    func preservesCancellationResultsCleanupAndOtherThrowingArguments() throws {
        let config = try #require(makeConfig(nil, "optional_try_for_ignored_error"))
        let source = """
            enum State: Error { case absent, cancelled }
            enum Payload: Error { case underlying(any Error) }
            enum Miss: Error { case one }
            func old() throws {}
            func recover() throws(State) {}
            func wrapped() throws(Payload) {}
            func cancel() throws(CancellationError) {}
            func value() throws(Miss) -> Int { 42 }
            func store(_ value: Int) throws(Miss) {}
            func check() throws {
                do { try old() } catch { /* best effort */ }
                do { try recover() } catch { /* best effort */ }
                do { try wrapped() } catch { /* best effort */ }
                do { try cancel() } catch { /* best effort */ }
                do { _ = try value() } catch { /* best effort */ }
                do { try store(value()) } catch { /* best effort */ }
                do { try store(0) } catch { print(error) }
                do { try store(0); try store(1) } catch { /* best effort */ }
                do { try store(0) } catch Miss.one { /* best effort */ }
            }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
