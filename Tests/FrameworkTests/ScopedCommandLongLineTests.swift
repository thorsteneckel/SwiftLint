import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ScopedCommandLongLineTests {
    enum CorrectionKind {
        case substitution, visitor, rewriter

        var identifier: String {
            switch self {
            case .substitution: "colon"
            case .visitor: "return_arrow_whitespace"
            case .rewriter: "redundant_void_return"
            }
        }

        func function(_ name: String, corrected: Bool) -> String {
            switch self {
            case .substitution:
                "func \(name)(value:\(corrected ? " " : "")Int) {}"
            case .visitor:
                corrected ? "func \(name)() -> Int { 0 }" : "func \(name)()->Int { 0 }"
            case .rewriter:
                corrected ? "func \(name)() {}" : "func \(name)() -> Void {}"
            }
        }
    }

    private func checkCorrection(kind: CorrectionKind, newline: String, enabling: Bool) throws {
        let indent = String(repeating: " ", count: 1100)
        let target = "\(indent)let targetText = \"😀\"; \(kind.function("target", corrected: false))"
        let targetFixed = "\(indent)let targetText = \"😀\"; \(kind.function("target", corrected: true))"
        let after = "\(indent)let afterText = \"😀\"; \(kind.function("after", corrected: false))"
        let afterFixed = "\(indent)let afterText = \"😀\"; \(kind.function("after", corrected: true))"
        let last = kind.function("last", corrected: false)
        let lastFixed = kind.function("last", corrected: true)
        let commands = enabling
            ? ["// swiftlint:disable \(kind.identifier)", "// swiftlint:enable:next \(kind.identifier) - 😀"]
            : ["// marker", "// swiftlint:disable:next \(kind.identifier) - 😀"]
        let ending = enabling ? "// swiftlint:enable \(kind.identifier)" : "// marker"
        let source = (["let initial = 0"] + commands + [target, after, ending, last]).joined(separator: newline)
        let expected = (["let initial = 0"] + commands + [
            enabling ? targetFixed : target,
            enabling ? after : afterFixed,
            ending,
            lastFixed,
        ]).joined(separator: newline)

        let configuration = try #require(makeConfig(nil, kind.identifier, skipDisableCommandTests: true))
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let corrections = linter.correct(using: storage)
        #expect(corrections[kind.identifier] == 2)
        #expect(file.contents == expected)
    }

    @Test(arguments: [
        (CorrectionKind.substitution, "\n"),
        (.visitor, "\n"),
        (.rewriter, "\n"),
        (.visitor, "\r\n"),
        (.rewriter, "\r\n"),
    ])
    func scopedEnableOnlyCorrectsTheLongTargetLine(kind: CorrectionKind, newline: String) throws {
        try checkCorrection(kind: kind, newline: newline, enabling: true)
    }

    @Test(arguments: [
        (CorrectionKind.substitution, "\n"),
        (.visitor, "\n"),
        (.rewriter, "\n"),
        (.visitor, "\r\n"),
        (.rewriter, "\r\n"),
    ])
    func scopedDisableProtectsTheLongTargetLine(kind: CorrectionKind, newline: String) throws {
        try checkCorrection(kind: kind, newline: newline, enabling: false)
    }
}
