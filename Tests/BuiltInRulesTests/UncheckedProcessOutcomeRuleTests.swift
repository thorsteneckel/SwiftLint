import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UncheckedProcessOutcomeRuleTests {
    #if os(macOS)
        @Test
        func findsExplicitSuccessStatusResultAndThrowingContracts() throws {
            let config = try #require(makeConfig(["severity": "error"], "unchecked_process_outcome"))
            let source = #"""
                import Foundation
                func checkedExitCode(_ program: URL) throws -> Int32 {
                    let child = Foundation.Process()
                    child.executableURL = program
                    child.arguments = []
                    try child.run()
                    child.waitUntilExit()
                    return 0
                }
                func commandSucceeded(_ program: URL) -> Bool {
                    let child = Process()
                    child.executableURL = program
                    do { try child.run() } catch { return false }
                    child.waitUntilExit()
                    return true
                }
                func executeSuccessfully(_ program: URL) -> Result<Void, any Error> {
                    let child = Process()
                    child.executableURL = program
                    do { try child.run() } catch { return .failure(error) }
                    child.waitUntilExit()
                    return .success(())
                }
                func runChecked(_ program: URL) throws {
                    let child = Process()
                    child.executableURL = program
                    try? child.run()
                    child.waitUntilExit()
                }
                func commandIsSuccessful(_ program: URL) -> Bool {
                    let child = Process()
                    child.executableURL = program
                    do { try child.run() } catch {}
                    child.waitUntilExit()
                    return true
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [7, 14, 21, 28, 34])
            #expect(results.count(where: { $0.reason.contains("launch errors") }) == 2)
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsExplicitStatusOrSignalPoliciesAndLaunchOnlyContracts() throws {
            let config = try #require(makeConfig(["severity": "error"], "unchecked_process_outcome"))
            let source = #"""
                import Foundation
                func commandSucceeded(_ program: URL) throws -> Bool {
                    let child = Process()
                    child.executableURL = program
                    try child.run()
                    child.waitUntilExit()
                    return child.terminationReason == .exit && [0, 7].contains(child.terminationStatus)
                }
                func launchSucceeded(_ program: URL) throws -> Bool {
                    let child = Process()
                    child.executableURL = program
                    try child.run()
                    child.waitUntilExit()
                    return true
                }
                func exitCode(_ program: URL) throws -> Int32 {
                    let child = Process()
                    child.executableURL = program
                    try child.run()
                    child.waitUntilExit()
                    return child.terminationStatus
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func keepsHandlersSharedReferencesWrappersAndLookalikes() throws {
            let config = try #require(makeConfig(["severity": "error"], "unchecked_process_outcome"))
            let source = #"""
                import Foundation
                func commandSucceeded(_ program: URL) throws -> Bool {
                    let child = Process()
                    child.executableURL = program
                    child.terminationHandler = { print($0.terminationStatus) }
                    try child.run()
                    child.waitUntilExit()
                    return true
                }
                func external(_ p: Process) {}
                func checkExitStatus(_ program: URL) throws {
                    let child = Process()
                    child.executableURL = program
                    external(child)
                    try child.run()
                    child.waitUntilExit()
                }
                struct Local {
                    func run() throws {}
                    func waitUntilExit() {}
                }
                func workerSucceeded(_ worker: Local) throws -> Bool {
                    try worker.run()
                    worker.waitUntilExit()
                    return true
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
