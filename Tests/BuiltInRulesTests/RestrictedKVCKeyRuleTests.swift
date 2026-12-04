import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RestrictedKVCKeyRuleTests {
    #if os(macOS)
        @Test
        func checksPrivateAccessOutsideTheDeclaringType() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "check_private_properties": true,
            ], "restricted_kvc_key"))
            let source = #"""
                import Foundation
                private final class Record: NSObject {
                    @objc private dynamic var state: String = ""
                    @objc dynamic private(set) var version: String = ""
                    @objc fileprivate dynamic var sibling: String = ""
                    @objc dynamic var _publicBinding: String = ""
                    func allowed(_ other: Record) -> Any? { other.value(forKey: "state") }
                }
                private typealias Alias = Record
                private func check(_ record: Alias, input: String) {
                    let hidden = "state"
                    _ = record.value(forKey: hidden)
                    record.setValue(input, forKey: "state")
                    _ = record.value(forKey: "version")
                    record.setValue(input, forKey: "version")
                    _ = record.value(forKey: "sibling")
                    _ = record.value(forKey: "_publicBinding")
                    _ = record.value(forKey: input)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [12, 13, 15])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsBindingsAutomaticChecksAndOverriddenLookupSeparate() throws {
            let config = try #require(makeConfig([
                "severity": "error",
            ], "restricted_kvc_key"))
            let source = #"""
                import Foundation
                private final class Record: NSObject {
                    @objc private dynamic var state: String = ""
                }
                private final class Routed: NSObject {
                    @objc private dynamic var state: String = ""
                    override func value(forKey key: String) -> Any? { "" }
                }
                private func check(_ record: Record, routed: Routed) {
                    _ = record.value(forKey: "state")
                    _ = routed.value(forKey: "state")
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func matchesConfiguredReceiverKeyPairsAndOverridesWithDocumentedPermissions() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "restricted_keys": ["ObjectiveC.NSObject:projectState", "ObjectiveC.NSObject:_documented"],
                "permitted_keys": ["ObjectiveC.NSObject:_documented"],
            ], "restricted_kvc_key"))
            let source = #"""
                import Foundation
                typealias Base = NSObject
                func check(_ object: Base, other: NSString, input: String) {
                    let first = "projectState"
                    let key = first
                    _ = object.value(forKey: key)
                    object.setValue(input, forKey: key)
                    _ = object.value(forKey: "_documented")
                    _ = other.value(forKey: key)
                    _ = object.value(forKeyPath: "projectState")
                    _ = object.value(forKey: input)
                }
                struct Foreign {
                    func value(forKey key: String) -> Any? { nil }
                }
                func check(_ object: Foreign) { _ = object.value(forKey: "projectState") }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 7])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func skipsSameTypeExtensionsCompetingGettersAndDynamicKeys() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "check_private_properties": true,
            ], "restricted_kvc_key"))
            let source = #"""
                import Foundation
                private final class Extended: NSObject { @objc private dynamic var state: String = "" }
                private typealias Alias = Extended
                extension Alias {
                    func own(_ other: Alias) -> Any? { other.value(forKey: "state") }
                }
                private final class Competing: NSObject {
                    @objc private dynamic var state: String = ""
                    @objc func getState() -> NSString { "published" }
                }
                private final class Routed: NSObject {
                    @objc private dynamic var state: String = ""
                    override func value(forKey key: String) -> Any? { "" }
                }
                private func check(_ first: Competing, other: Routed, input: String) {
                    _ = first.value(forKey: "state")
                    _ = other.value(forKey: "state")
                    _ = first.value(forKey: "state" + input)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func permitsPrivateBindingsByQualifiedReceiver() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "check_private_properties": true,
                "permitted_keys": ["main.Record:state"],
            ], "restricted_kvc_key"))
            let source = #"""
                import Foundation
                private final class Record: NSObject { @objc private dynamic var state: String = "" }
                private final class Other: NSObject { @objc private dynamic var state: String = "" }
                private func read(_ allowed: Record, other: Other) {
                    _ = allowed.value(forKey: "state")
                    _ = other.value(forKey: "state")
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line) == [6])
        }

        @Test
        func requiresFullyQualifiedReceiverAndKey() {
            #expect(makeConfig(["restricted_keys": ["state"]], "restricted_kvc_key") == nil)
            #expect(makeConfig(["permitted_keys": ["Record:state"]], "restricted_kvc_key") == nil)
            #expect(makeConfig(["restricted_keys": ["Demo.Record:"]], "restricted_kvc_key") == nil)
        }
    #endif
}
