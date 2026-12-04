import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TransportDateFormatterTimeZoneTests {
    @Test
    func checksKnownTransportFormatsAndLocalState() throws {
        let options = ["transport_formats": ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mmX", "yyyy-MM-dd'T'HH:mm'Z'"]]
        let config = try #require(makeConfig(options, TransportDateFormatterTimeZoneRule.identifier))
        let example = Example(code: """
            import Foundation
            func parse(_ text: String) {
                let plain = DateFormatter()
                plain.locale = Locale(identifier: "en_US_POSIX")
                plain.dateFormat = "yyyy-MM-dd HH:mm"
                _ = plain.date(from: text)
                let explicit = DateFormatter()
                explicit.timeZone = TimeZone(secondsFromGMT: 0)
                explicit.dateFormat = "yyyy-MM-dd HH:mm"
                _ = explicit.date(from: text)
                let zoned = DateFormatter()
                zoned.dateFormat = "yyyy-MM-dd'T'HH:mmX"
                _ = zoned.date(from: text)
                let quoted = DateFormatter()
                quoted.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
                _ = quoted.date(from: text)
            }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [6, 16])
    }
}
