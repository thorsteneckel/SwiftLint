import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TimeoutCheckpointRuleTests {
    @Test
    func checksUnboundedLoopsAndSwallowedCancellation() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "timeout_wrapper_usrs": [Self.wrapper],
        ], "timeout_checkpoint"))
        let source = #"""
            func withDeadline(_ budget: Int, operation: () async throws -> Void) async rethrows {
                try await operation()
            }
            func yieldOnly() async {
                await withDeadline(10) { while true { await Task.yield() } }
            }
            func swallowed() async {
                await withDeadline(10, operation: {
                    repeat { try? Task.checkCancellation() } while true
                })
            }
            func outsideCheck() async throws {
                try await withDeadline(10) {
                    try Task.checkCancellation()
                    while true { await Task.yield() }
                }
            }
            func nestedOwner() async {
                await withDeadline(10) {
                    while true {
                        let other = { try Task.checkCancellation() }
                        _ = other
                        await Task.yield()
                    }
                }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 9, 15, 20])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func keepsCooperativeExitsAndCancellationAwareSuspensions() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "timeout_wrapper_usrs": [Self.wrapper],
        ], "timeout_checkpoint"))
        let source = #"""
            func withDeadline(_ budget: Int, operation: () async throws -> Void) async rethrows {
                try await operation()
            }
            func checked() async throws {
                try await withDeadline(10) { while true { try Task.checkCancellation(); await Task.yield() } }
            }
            func breaks() async {
                await withDeadline(10) { while true { if Task.isCancelled { break }; await Task.yield() } }
            }
            func returns() async {
                await withDeadline(10) { while true { guard !Task.isCancelled else { return }; await Task.yield() } }
            }
            func sleeps() async throws {
                try await withDeadline(10) { while true { try await Task.sleep(nanoseconds: 10) } }
            }
            func next() async { await Task.yield() }
            func unknown() async {
                await withDeadline(10) { while true { await next() } }
            }
            func checksCondition() async {
                await withDeadline(10) { while !Task.isCancelled { await Task.yield() } }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.isEmpty)
    }

    @Test
    func checksConfiguredRangeThresholdAndWork() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "timeout_wrapper_usrs": [Self.wrapper],
            "minimum_iterations": 8,
        ], "timeout_checkpoint"))
        let source = #"""
            func withDeadline(_ budget: Int, operation: () async throws -> Void) async rethrows {
                try await operation()
            }
            func ranges() async {
                await withDeadline(10) {
                    var sum = 0
                    for index in 0..<8 { sum &+= index }
                    print(sum)
                }
                await withDeadline(10) {
                    var sum: UInt64 = 0
                    for _ in 1...8 { sum &+= 1 }
                    print(sum)
                }
                await withDeadline(10) {
                    var sum = 0
                    for index in 0..<7 { sum &+= index }
                    print(sum)
                }
                await withDeadline(10) {
                    for _ in 0..<20 {}
                }
                await withDeadline(10) {
                    var sum = 0
                    for index in 0..<20 {
                        if Task.isCancelled { break }
                        sum &+= index
                    }
                    print(sum)
                }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [7, 12])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func matchesOnlyRegisteredSynchronousWorkAndTheTimedClosure() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "timeout_wrapper_usrs": [Self.wrapper, "s:4main9withHooks9whenReady9operationyyyXE_yyYaXEtYaF"],
            "uninterruptible_call_usrs": ["s:4main6costlyyyF"],
        ], "timeout_checkpoint"))
        let source = #"""
            func withDeadline(_ budget: Int, operation: () async throws -> Void) async rethrows {
                try await operation()
            }
            func withDeadline(_ budget: String, operation: () async throws -> Void) async rethrows {
                try await operation()
            }
            func withHooks(whenReady: () -> Void, operation: () async -> Void) async { whenReady(); await operation() }
            func costly() {}
            func costly(_ label: String) {}
            func fixture() async {
                await withDeadline(10) { costly() }
                await withDeadline(10) { costly("short") }
                await withDeadline("other") { costly() }
                await withHooks(whenReady: {}) { costly() }
                await withDeadline(10) {
                    let other = { costly() }
                    _ = other
                }
                await withDeadline(10) {
                    for _ in 0..<8 { costly() }
                }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [11])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func leavesRangesOptionalUntilTheProjectSetsABudget() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "timeout_wrapper_usrs": [Self.wrapper],
        ], "timeout_checkpoint"))
        let source = #"""
            func withDeadline(_ budget: Int, operation: () async throws -> Void) async rethrows {
                try await operation()
            }
            func example() async {
                await withDeadline(10) {
                    var value = 0
                    for index in 0..<1_000_000 { value &+= index }
                    print(value)
                }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.isEmpty)
    }

    @Test
    func checksLaterRangesAndDiscardedCancellationResults() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "timeout_wrapper_usrs": [Self.wrapper, "s:4main9withHooks9whenReady9operationyyyXE_yyYaXEtYaF"],
            "minimum_iterations": 8,
        ], "timeout_checkpoint"))
        let source = #"""
            func withDeadline(_: Int, operation: () async throws -> Void) async rethrows { try await operation() }
            func withHooks(whenReady: () -> Void, operation: () async -> Void) async { whenReady(); await operation() }
            func costly() {}
            func fixture() async {
                await withHooks(whenReady: costly) { while true { await Task.yield() } }
                await withDeadline(10) {
                    var sum = 0
                    for index in 0..<3 { sum &+= index }
                    for index in -1..<7 { sum &+= index }
                    print(sum)
                }
                await withDeadline(10) {
                    while true { _ = Task.isCancelled; try? await Task.sleep(nanoseconds: 1) }
                }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [9, 13])
    }

    @Test
    func validatesWrapperIdentifiersAndIterationCounts() {
        #expect(makeConfig(["timeout_wrapper_usrs": ["withDeadline"]], "timeout_checkpoint") == nil)
        #expect(makeConfig(["minimum_iterations": -1], "timeout_checkpoint") == nil)
    }

    private static let wrapper = "s:4main12withDeadline_9operationySi_yyYaKXEtYaKF"
}
