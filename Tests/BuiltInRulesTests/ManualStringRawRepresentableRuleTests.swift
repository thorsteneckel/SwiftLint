import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ManualStringRawRepresentableRuleTests {
    @Test
    func checksBothConversionsAndTheUnknownValueContract() throws {
        let config = try #require(makeConfig(nil, ManualStringRawRepresentableRule.identifier))
        let source = """
            enum WireState: RawRepresentable {
                case ready, waiting
                var rawValue: String { switch self { case .ready: "READY"; case .waiting: "wait" } }
                init?(rawValue input: String) {
                    switch input {
                    case "wait": self = .waiting
                    case "READY": self = .ready
                    default: return nil
                    }
                }
            }
            """
        let changes = [
            (source, [1]),
            ("/* 👨‍👩‍👧‍👦 */\n" + source, [2]),
            ("/// A documented state.\n" + source, [2]),
            ("// swiftlint:disable:next manual_string_raw_representable\n" + source, []),
            (source + " // Outside the enum", [1]),
            (source.replacingOccurrences(of: "case ready, waiting", with: "case ready, /* kept */ waiting"), []),
            (source.replacingOccurrences(of: "default: return nil", with: "default: self = .waiting"), []),
            (source.replacingOccurrences(of: "case \"READY\":", with: "case \"ready\":"), []),
            (source.replacingOccurrences(of: "case \"wait\": self", with: "case \"wait\", \"WAIT\": self"), []),
            (source + "\nextension WireState: Codable {}", []),
        ]
        for (code, expected) in changes {
            let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line) == expected)
        }
    }
}
