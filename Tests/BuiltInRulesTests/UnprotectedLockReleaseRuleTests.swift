@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnprotectedLockReleaseRuleTests {
    @Test(arguments: [
        "do { try body() } catch { throw error }",
        "do { try body() } catch { return }",
        "do { try body() }",
        "try body()",
    ])
    func reportsAnEscapingErrorOrEarlyReturn(statement: String) throws {
        let source = """
        func run(_ gate: any NSLocking, body: @escaping () throws -> Void) throws {
            gate.lock()
            \(statement)
            gate.unlock()
        }
        """
        let rule = try UnprotectedLockReleaseRule(configuration: ["severity": "error"])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [3])
        #expect(result.map(\.severity) == [.error])
    }

    @Test(arguments: [
        "try body(value)",
        "try body(42)",
        "do { try body(value) } catch { throw error }",
    ])
    func reportsOrdinaryValueArguments(statement: String) {
        let source = """
            func run(_ gate: NSLock, value: Swift.Int, body: (Int) throws -> Void) rethrows {
                gate.lock()
                \(statement)
                gate.unlock()
            }
            """
        let findings = UnprotectedLockReleaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(findings.map(\.location.line) == [3])
    }

    @Test(arguments: [
        "func run(_ x: Door, body: () throws -> Void) throws { x.lock(); try body(); x.unlock() }",
        "func run(_ x: NSLock, y: NSLock, body: () throws -> Void) throws { x.lock(); try body(); y.unlock() }",
        "func run(_ x: NSLock, body: () throws -> Void) throws { defer { clean() }; x.lock(); try body(); x.unlock() }",
        "func run(_ x: NSLock, body: () throws -> Void) throws { x.lock(); try! body(); x.unlock() }",
        "func run(_ x: NSLock, body: () throws(Never) -> Void) throws { x.lock(); try body(); x.unlock() }",
        "func run(_ x: NSLock, body: (NSLock) throws -> Void) throws { x.lock(); try body(x); x.unlock() }",
        "func run(_ x: NSLock, body: (Int) throws -> Void) throws { x.lock(); try body(takeLock(x)); x.unlock() }",
        "func run(_ x: NSLock, body: () throws -> Void) throws { x.lock(); do { try body() } catch {}; x.unlock() }",
        """
        struct Container {
            struct NSLock {}
            func run(_ x: NSLock, body: () throws -> Void) throws { x.lock(); try body(); x.unlock() }
        }
        """,
        """
        struct NSLock {}
        func run(_ x: NSLock, body: () throws -> Void) throws { x.lock(); try body(); x.unlock() }
        """,
        """
        func run(_ x: NSLock, body: () throws -> Void) throws {
            let body = anotherCallback
            x.lock()
            try body()
            x.unlock()
        }
        """,
    ])
    func requiresAMatchingLockAndProvenFailurePath(source: String) {
        #expect(UnprotectedLockReleaseRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }
}
