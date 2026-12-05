@testable import SwiftLintBuiltInRules
import Testing

struct InvalidFopenModeRuleTests {
    @Test(arguments: ["r", "w+", "rb+", "a+be", "wx", "wb+x", "re", "a\0"])
    func commonModes(_ mode: String) {
        #expect(InvalidFopenModeRule.Library.darwin.problem(in: mode) == nil)
        #expect(InvalidFopenModeRule.Library.glibc.problem(in: mode) == nil)
    }

    @Test(arguments: ["", "R", "+r", "rw", "r\0+", "r🚀", "w?a"])
    func unsupportedModes(_ mode: String) {
        #expect(InvalidFopenModeRule.Library.darwin.problem(in: mode) != nil)
        #expect(InvalidFopenModeRule.Library.glibc.problem(in: mode) != nil)
    }

    @Test(arguments: ["rc", "rm", "rme", "r,ccs=UTF-8", "a+,ccs=ISO-8859-1"])
    func glibcExtensions(_ mode: String) {
        #expect(InvalidFopenModeRule.Library.glibc.problem(in: mode) == nil)
        #expect(InvalidFopenModeRule.Library.darwin.problem(in: mode) != nil)
    }

    @Test
    func missingEncoding() {
        #expect(InvalidFopenModeRule.Library.glibc.problem(in: "r,ccs=") != nil)
    }
}
