import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OptionalTryForIgnoredErrorRuleTests {
    @Test
    func checksACompleteTypedErrorDomainAndConfiguredIntent() throws {
        let config = try #require(makeConfig([
            "intent_comments": ["best effort", "bewusst ignoriert"], "severity": "error",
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
