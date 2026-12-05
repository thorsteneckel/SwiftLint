import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TypedLocalKVCPropertyRuleTests {
    #if os(macOS)
        @Test
        func checksTypedReadsWritesAndDeclarationAfterUse() throws {
            let config = try #require(makeConfig(["severity": "error"], "typed_local_kvc_property"))
            let source = #"""
                import Foundation
                private final class Record: NSObject {
                    @objc dynamic var name: String?
                    @objc dynamic var count: Int = 0
                    func read() -> String? { self.value(forKey: "name") as? String }
                    func scalar() -> Int { value(forKey: "count") as! Int }
                    func write(_ value: String?) { setValue(value, forKey: "name") }
                    func clear() { self.setValue(nil, forKey: "name") }
                    func cocoa() -> NSNumber? { value(forKey: "number") as? NSNumber }
                    @objc dynamic var number: NSNumber?
                }
                private func display(_ item: Record) -> String? { item.value(forKey: "name") as? String }
                private func update(_ item: Record, _ name: String?) { item.setValue(name, forKey: "name") }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 6, 7, 8, 9, 12, 13])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsExplicitBridgesUntypedSettersAndDynamicKeys() throws {
            let config = try #require(makeConfig(["severity": "error"], "typed_local_kvc_property"))
            let source = #"""
                import Foundation
                private final class Record: NSObject {
                    @objc dynamic var name: String?
                    @objc dynamic var count: Int = 0
                    func untyped(_ input: Any?) { setValue(input, forKey: "name") }
                    func nilScalar() { setValue(nil, forKey: "count") }
                    func bridge() -> NSString? { value(forKey: "name") as? NSString }
                    func dynamic(_ key: String) -> String? { value(forKey: key) as? String }
                    func path() -> String? { value(forKeyPath: "name") as? String }
                    func untypedRead() -> Any? { value(forKey: "name") }
                }
                @MainActor private func isolated(_ record: Record) -> String? {
                    record.value(forKey: "name") as? String
                }
                final class OpenToExtensions: NSObject {
                    @objc dynamic var name: String?
                    func read() -> String? { value(forKey: "name") as? String }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func excludesCustomizedSelectorSearchValidationAndExtensions() throws {
            let config = try #require(makeConfig(["severity": "error"], "typed_local_kvc_property"))
            let source = #"""
                import Foundation
                private final class Alias: NSObject {
                    @objc dynamic var name: String?
                    @objc(getName) func alternate() -> NSString { "different" }
                    func read() -> String? { value(forKey: "name") as? String }
                }
                private final class Competing: NSObject {
                    @objc dynamic var name: String?
                    @objc dynamic var getName: String?
                    func read() -> String? { value(forKey: "name") as? String }
                }
                private final class Routed: NSObject {
                    @objc dynamic var name: String?
                    override func value(forKey key: String) -> Any? { "custom" }
                    func read() -> String? { value(forKey: "name") as? String }
                }
                private final class Validated: NSObject {
                    @objc dynamic var name: String?
                    func validateName(_ text: String) -> Bool { !text.isEmpty }
                    func read() -> String? { value(forKey: "name") as? String }
                }
                private final class Extended: NSObject {
                    @objc dynamic var name: String?
                    func read() -> String? { value(forKey: "name") as? String }
                }
                extension Extended { func helper() {} }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
