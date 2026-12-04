@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PublicMethodCountRuleTests {
    @Test
    func countsMethodsAtTheMatchingQualifiedTypeAndSeverity() throws {
        let source = """
            public struct API { public class Service { public func load() {} } }
            public extension API.Service {
                func load(_ id: Int) {}
                internal func helper() {}
                static func reset() {}
            }
            public struct Other { public class Service {} }
            extension Other.Service { public func load() {} }
            """
        let rule = try PublicMethodCountRule(configuration: ["warning": 1, "error": 2])
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .error)
        #expect(violations.first?.location.line == 1)
    }

    @Test
    func skipsConditionalMethodsAndConstrainedExtensions() throws {
        let source = """
            public class Box<T> {
                #if DEBUG
                public func debug() {}
                #endif
                public init() {}
                public var value: Int { 1 }
            }
            extension Box where T == Int { public func intValue() {} }
            """
        let rule = try PublicMethodCountRule(configuration: ["warning": 0])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }
}
