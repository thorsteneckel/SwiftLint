@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MixedNumberedLocalNamesRuleTests {
    @Test
    func severityAndExclusionsAreRespected() throws {
        let file = SwiftLintFile(contents: "func f() { let frame1 = 1; let frame_2 = 2 }")
        let defaultRule = MixedNumberedLocalNamesRule()
        let excluded = try MixedNumberedLocalNamesRule(configuration: ["excluded_stems": ["frame"]])
        let errorRule = try MixedNumberedLocalNamesRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(excluded.validate(file: file).isEmpty)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidConfigurationIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: MixedNumberedLocalNamesRule.identifier)) {
            try MixedNumberedLocalNamesRule(configuration: ["excluded_stems": true])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: MixedNumberedLocalNamesRule.identifier)) {
            try MixedNumberedLocalNamesRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func firstStyleIsTrackedSeparatelyForEachStem() {
        let source = """
        func f() {
            let frame1 = 1
            let other_1 = 1
            let frame_2 = 2
            let other2 = 2
            let frame3 = 3
            let frame_4 = 4
        }
        """
        let violations = MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [4, 5, 7])
    }

    @Test
    func checksCamelCaseStemsAndRespectsExactExclusions() throws {
        let source = """
        func f() {
            let frameBuffer1 = 1
            let frameBuffer_2 = 2
            let framebuffer_3 = 3
            let SHA256 = 1
            let SHA_512 = 2
        }
        """
        let defaultViolations = MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(defaultViolations.map(\.location.line) == [3])
        let excluded = try MixedNumberedLocalNamesRule(configuration: ["excluded_stems": ["frameBuffer"]])
        #expect(excluded.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        func f() {
            let frameBuffer1 = 1
            // swiftlint:disable mixed_numbered_local_names
            let frameBuffer_2 = 2
            // swiftlint:enable mixed_numbered_local_names
            let frameBuffer_3 = 3
        }
        """
        let configuration = try #require(makeConfig(nil, MixedNumberedLocalNamesRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.map(\.location.line) == [6])
    }

    @Test
    func comparesSupportedModifiedLocalBindings() {
        let source = """
        func f(_ object: AnyObject) {
            weak var frame1: AnyObject? = object
            weak var frame_2: AnyObject? = object
            unowned let owner1 = object
            unowned(unsafe) let owner_2 = object
            nonisolated(unsafe) let cache1 = object
            nonisolated(unsafe) let cache_2 = object
        }
        """
        let violations = MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [3, 5, 7])
    }

    @Test
    func attributesStillResetTheComparison() {
        let source = """
        func f(_ object: AnyObject) {
            weak var frame1: AnyObject? = object
            @Example weak var frame_2: AnyObject? = object
            weak var frame3: AnyObject? = object
        }
        """
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func scopesAndBoundariesRemainIndependent() {
        let source = """
        let frame1 = 1
        let frame_2 = 2
        func f() {
            let frame1 = 1
            if flag { let frame_2 = 2 }
            #if DEBUG
            work()
            #endif
            let frame_2 = 2
            #example()
            let frame3 = 3
        }
        """
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "@example func f() { let frame1 = 1; let frame_2 = 2 }",
        "@example struct S { func f() { let frame1 = 1; let frame_2 = 2 } }",
        "#example { func f() { let frame1 = 1; let frame_2 = 2 } }",
        "#if DEBUG\nfunc f() { let frame1 = 1; let frame_2 = 2 }\n#endif",
    ])
    func ignoresMacroAndConditionalAncestors(source: String) {
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    private static let attributedDeclarationSources: [String] = [
        "struct S { @available(*, deprecated) var value: Int = { func inner() { " +
            "let frame1 = 1; let frame_2 = 2 }; return 0 }() }",
        "struct S { @available(*, deprecated) init() { func inner() { " +
            "let frame1 = 1; let frame_2 = 2 } } }",
        "struct S { @available(*, deprecated) subscript(i: Int) -> Int { func inner() { " +
            "let frame1 = 1; let frame_2 = 2 }; return i } }",
        "struct S { var value: Int { @available(*, deprecated) get { func inner() { " +
            "let frame1 = 1; let frame_2 = 2 }; return 0 } } }",
        "class S { @available(*, deprecated) deinit { func inner() { " +
            "let frame1 = 1; let frame_2 = 2 } } }",
    ]

    @Test(arguments: Self.attributedDeclarationSources)
    func ignoresAttributedDeclarationAncestors(source: String) {
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "struct S { var value: Int = { func inner() { let frame1 = 1; let frame_2 = 2 }; return 0 }() }",
        "struct S { init() { func inner() { let frame1 = 1; let frame_2 = 2 } } }",
        "struct S { subscript(i: Int) -> Int { func inner() { let frame1 = 1; let frame_2 = 2 }; return i } }",
        "struct S { var value: Int { get { func inner() { let frame1 = 1; let frame_2 = 2 }; return 0 } } }",
        "class S { deinit { func inner() { let frame1 = 1; let frame_2 = 2 } } }",
    ])
    func checksUnattributedDeclarationAncestors(source: String) {
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func ignoresAttributedEnclosingClosureSignature() {
        let source = "func outer() { let c = { @Sendable in func inner() { " +
            "let frame1 = 1; let frame_2 = 2 } } }"
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksFunctionInsideUnattributedClosure() {
        let source = "func outer() { let c = { () in func inner() { let frame1 = 1; let frame_2 = 2 } } }"
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func nestedAttributedClosureDoesNotResetOuterFunctionStyle() {
        let source = "func outer() { let frame1 = 1; let c = { @Sendable in work() }; let frame_2 = 2 }"
        #expect(MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "func f() { let emoji = \"😀\"; let frame1 = 1; let frame_2 = 2 }"
        let violations = MixedNumberedLocalNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 50)
    }
}
