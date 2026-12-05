@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExplicitPublicAnySignatureRuleTests {
    @Test
    func reportsEachDirectParameterAndResult() {
        let source = "public func f(_ value: Any, other: Any) -> Any { value }"
        let result = ExplicitPublicAnySignatureRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 3)
        #expect(result.allSatisfy { $0.severity == .warning })
        #expect(result.map(\.location.character) == [24, 36, 44])
    }

    @Test
    func initializerAndSyntacticVisibility() {
        let source = """
        internal struct Container {
          public init(_ value: Any) {}
          public func value() -> Any { 0 }
        }
        public extension Container { func inferred(_ value: Any) {} }
        """
        let result = ExplicitPublicAnySignatureRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 3])
    }

    @Test(arguments: [
        "func f(_ value: Any) {}",
        "public func f(_ value: Any?) {}",
        "public func f(_ value: [Any]) {}",
        "public func f(_ value: Swift.Any) {}",
        "public func f(_ value: AnyObject) {}",
        "public func f(_ value: any P) {}",
        "public typealias Item = Any\npublic func f(_ value: Item) {}",
        "public protocol P { func f(_ value: Any) }",
        "@objc public func f(_ value: Any) {}",
        "@objcMembers class C { public func f(_ value: Any) {} }",
        "@objc extension C { public func f(_ value: Any) {} }",
        "@IBAction public func f(_ value: Any) {}",
        "#example({ class C { public func f(_ value: Any) {} } })",
        "@Feature({ class C { public func f(_ value: Any) {} } }) func ignored() {}",
    ])
    func excludesOutsideScope(source: String) {
        #expect(ExplicitPublicAnySignatureRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func attributedParameterAndOtherSignatureTypesAreChecked() {
        let source = "public func f(@Example _ x: Any, _ y: Any) -> Any { y }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = ExplicitPublicAnySignatureRule().validate(file: file)
        #expect(result.count == 3)
    }

    @Test(arguments: [
        "@MainActor public func f(_ value: Any) {}",
        "@MainActor public struct S { public init(_ value: Any) {} }",
        "@Feature struct S { public func f(_ value: Any) {} }",
        "open class C { open func f(_ value: Any) {} }",
        "@objcMembers class C { @nonobjc public func f(_ value: Any) {} }",
        "@objcMembers class Outer { struct Inner { public func f(_ value: Any) {} } }",
        "let action = { @MainActor in struct S { public func f(_ value: Any) {} } }",
    ])
    func checksExplicitlyAccessibleAttributedDeclarations(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = ExplicitPublicAnySignatureRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
    }

    @Test
    func ignoresObjectiveCAndKeepsOtherAttributedMembers() {
        let source = """
        @MainActor public class C {
            @objc public func bridged(_ value: Any) {}
            public func swift(_ value: Any) {}
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = ExplicitPublicAnySignatureRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test
    func checksConditionalBranchesAsWritten() {
        let source = "#if FIRST\npublic func f(_ x: Any) {}\n#else\npublic func g() -> Any { 0 }\n#endif"
        let result = ExplicitPublicAnySignatureRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 4])
    }

    @Test
    func reportsUnicodeAndCRLFLocations() {
        let source = "let emoji = \"😀\"; public func f(_ x: Any) {}\r\npublic func g() -> Any { 0 }"
        let result = ExplicitPublicAnySignatureRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.map(\.location.line) == [1, 2])
        #expect(result.map(\.location.character) == [38, 20])
    }

    @Test
    func honorsSeverityAndRejectsInvalidConfiguration() throws {
        let rule = try ExplicitPublicAnySignatureRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "public func f(_ x: Any) {}")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: ExplicitPublicAnySignatureRule.identifier)) {
            try ExplicitPublicAnySignatureRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        @MainActor public func first(_ x: Any) {}
        // swiftlint:disable explicit_public_any_signature
        @MainActor public func ignored(_ x: Any) {}
        // swiftlint:enable explicit_public_any_signature
        @MainActor public func last(_ x: Any) {}
        """
        let config = try #require(makeConfig(nil, ExplicitPublicAnySignatureRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
