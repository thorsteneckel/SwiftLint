@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ValueDataClassRuleTests {
    @Test
    func distinguishesStoredReadsFromIdentityAndEscapingUses() throws {
        let config = try #require(makeConfig(nil, ValueDataClassRule.identifier))
        let file = Example(code: """
            private final class Point {
                let x: Int
                let label: String
                init(_ x: Int, label: String) { self.x = x; self.label = label }
            }
            private final class Key { let id: Int; init(_ id: Int) { self.id = id } }
            private final class Box { let id: Int; init(_ id: Int) { self.id = id } }
            func use(_ n: Int) {
                let point = Point(n, label: "é")
                print(point.x, point.label, Point(n, label: "").x)
                let key = Key(n)
                print(key.id, ObjectIdentifier(key))
                let box = Box(n)
                let erased: Any = box
                print(box.id, erased)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [1])
    }

    @Test
    func retainsPublicClassesBehaviorExtensionsAndConditionalConsumers() throws {
        let config = try #require(makeConfig(nil, ValueDataClassRule.identifier))
        let file = Example(code: """
            public final class API { let n: Int; init(_ n: Int) { self.n = n } }
            private final class Rich { let n: Int; init(_ n: Int) { self.n = n + 1 } }
            private final class Extra { let n: Int; init(_ n: Int) { self.n = n } }
            extension Extra { var doubled: Int { n * 2 } }
            private final class Mode { let n: Int; init(_ n: Int) { self.n = n } }
            func use() {
                let sample = Mode(2)
                print(API(2).n, Rich(2).n, Extra(2).n, sample.n)
                #if LEGACY
                print(ObjectIdentifier(sample))
                #endif
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
