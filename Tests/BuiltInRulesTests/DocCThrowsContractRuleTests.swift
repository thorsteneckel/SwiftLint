import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCThrowsContractRuleTests {
    @Test
    func checksTheDeclaredEffectsOfDocumentedAPIs() throws {
        let config = try #require(makeConfig(nil, "docc_throws_contract"))
        let source = #"""
            protocol Store {
                /// Opens the store.
                init() throws
                /// One record.
                var record: Int { get async throws }
                /// - Throws: On read failure.
                subscript(_ index: Int) -> Int { get }
            }
            struct StoreImpl {
                /// - Throws: On failure.
                init() {}
                /** Returns its input. */
                func run(_ f: () throws -> Int) rethrows -> Int { try f() }
                /// - Throws: Never.
                func zero() throws(Swift.Never) {}
                /// A value.
                /// - Throws:
                ///   When the file is absent.
                var value: Int { get throws { 0 } }
            }
            """#
        #expect([source].violations(config: config).compactMap(\.location.line).sorted() == [3, 5, 7, 11, 13, 15])
    }

    @Test
    func comparesOnlyConcreteAndUnambiguousTypedErrors() throws {
        let config = try #require(makeConfig(nil, "docc_throws_contract"))
        let source = #"""
            enum InputFailure: Error { case invalid }
            struct OutputFailure: Swift.Error {}
            typealias StorageFailure = InputFailure
            /// - Throws: ``OutputFailure`` when writing fails.
            func read() throws(InputFailure) {}
            /// - Throws: `InputFailure`: an invalid input.
            func validate() throws(InputFailure) {}
            /// - Throws: `StorageFailure` if storage fails.
            func save() throws(InputFailure) {}
            /// - Throws: `OutputFailure` when saving fails.
            func flush() throws(StorageFailure) {}
            /// - Throws: `OutputFailure` or `InputFailure`.
            func write() throws(InputFailure) {}
            /// - Throws: An error forwarded by the dependency.
            func delegated() throws {}
            /// - Throws: `InputFailure.invalid` when reading fails.
            func copy() throws(OutputFailure) {}
            /// - Throws: `InputFailure.factory` when reading fails.
            func finish() throws(OutputFailure) {}
            """#
        #expect([source].violations(config: config).compactMap(\.location.line).sorted() == [5, 17])
    }

    @Test
    func distinguishesDocFieldsFromCodeAndDetachedComments() throws {
        let config = try #require(makeConfig(nil, "docc_throws_contract"))
        let source = #"""
            /**
             * Loads data.
             * - Throws: A read error.
             */
            func plain() {}
            /// A code example.
            /// ````swift
            /// ```
            /// - Throws: Only in code.
            /// ````
            /// > - Throws: Quoted.
            ///     - Throws: Indented code.
            func example() {}
            /// - Throws: Detached.

            func separate() {}
            // - Throws: Ordinary comment.
            func ordinary() {}
            /// Summary.
            /// - Throws:
            func empty() throws {}
            /// - Throws: Irrelevant.
            let action: () throws -> Void = {}
            /// <!--
            /// - Throws: Hidden.
            /// -->
            func hidden() {}
            """#
        #expect([source].violations(config: config).compactMap(\.location.line).sorted() == [5, 21])
    }
}
