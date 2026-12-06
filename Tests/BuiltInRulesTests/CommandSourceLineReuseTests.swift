@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CommandSourceLineReuseTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func preservesLocationsForManyCommands(newline: String) {
        let validPrefix = "// 😀 swiftlint:enable "
        let invalidPrefix = "// 😀xswiftlint:enable "
        let source = (0..<400).map { index in
            (index.isMultiple(of: 2) ? validPrefix : invalidPrefix) + "unused_import"
        }.joined(separator: newline)
        let file = SwiftLintFile(contents: source)

        #expect(file.commands.count == 400)
        let invalid = InvalidSwiftLintCommandRule().validate(file: file)
        #expect(invalid.count == 200)
        #expect(invalid.map(\.location.line) == stride(from: 2, through: 400, by: 2).map { Optional($0) })

        let blanket = BlanketDisableCommandRule().validate(file: file)
        #expect(blanket.count == 400)
        #expect(blanket.map(\.location.line) == (1...400).map { Optional($0) })
        let columns = (0..<400).map { index in
            Optional((index.isMultiple(of: 2) ? validPrefix : invalidPrefix).utf16.count + 1)
        }
        #expect(blanket.map(\.location.character) == columns)
    }
}
