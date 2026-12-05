@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LeadingZeroFileModeRuleTests {
    @Test(arguments: [
        "chmod(path, 0755)",
        "fchmod(fd, 0755)",
        "lchmod(path, 0755)",
        "mkdir(path, 0755)",
        "mkfifo(path, 0755)",
        "creat(path, 0755)",
        "umask(0755)",
        "mknod(path, 0755, device)",
        "mknodat(fd, path, 0755, device)",
        "mkdirat(fd, path, 0755)",
        "mkfifoat(fd, path, 0755)",
        "fchmodat(fd, path, 0755, 0)",
        "open(path, flags, 0755)",
        "openat(fd, path, flags, 0755)",
    ])
    func reportsTheModeArgument(call: String) {
        for module in ["Darwin", "Glibc"] {
            let code = "\(module).\(call)"
            let position = code.distance(from: code.startIndex, to: code.firstRange(of: "0755")!.lowerBound) + 1
            let file = SwiftLintFile(contents: "import \(module)\n\(code)")
            let locations = LeadingZeroFileModeRule().validate(file: file).map(\.location)
            #expect(locations.map(\.line) == [2])
            #expect(locations.map(\.character) == [position])
        }
    }

    @Test(arguments: [
        "Darwin.openat(0755, path, 0644, 0o600)",
        "Darwin.fchmodat(0755, path, 0o755, 0644)",
        "Darwin.chmod(path, mode_t(0755))",
        "Darwin.chmod(path, 0x755)",
        "Other.Darwin.chmod(path, 0755)",
        "func f() { let Darwin = Files(); Darwin.chmod(path, 0755) }",
        "let f = { [Darwin = fs] in Darwin.chmod(path, 0755) }",
        "struct Darwin { static func chmod(_ path: String, _ amount: Int) {} }; Darwin.chmod(path, 0755)",
    ])
    func ignoresOtherArgumentsAndLookalikes(call: String) {
        let file = SwiftLintFile(contents: "import Darwin\n\(call)")
        #expect(LeadingZeroFileModeRule().validate(file: file).isEmpty)
    }
}
