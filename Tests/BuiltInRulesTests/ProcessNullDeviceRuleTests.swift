import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ProcessNullDeviceRuleTests {
    @Test
    func onlyReportsDirectProcessStreamHandles() throws {
        let config = try #require(makeConfig(nil, "process_null_device"))
        let source = #"""
            func redirect(_ process: Foundation.Process, other: CustomProcess) {
                process.standardOutput = FileHandle(forWritingAtPath: "/dev/null")
                process.standardInput = FileHandle(forReadingAtPath: #"/dev/null"#)!
                process.standardError = FileHandle(forUpdatingAtPath: "/dev/null")
                process.standardInput = FileHandle(forWritingAtPath: "/dev/null")
                other.standardOutput = FileHandle(forWritingAtPath: "/dev/null")
                let owned = FileHandle(forWritingAtPath: "/dev/null")
                process.standardError = owned
                process.standardOutput = FileHandle(forWritingAtPath: path)
            }
            """#
        #expect(violations(Example(code: source), config: config).compactMap(\.location.line).sorted() == [2, 3, 4])
    }
}
