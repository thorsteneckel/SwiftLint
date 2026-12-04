import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PackageReleaseRequirementRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit), arguments: [false, true])
    func checksReleaseRequirements(allowPinned: Bool) throws {
        let source = #"""
            import PackageDescription
            let url = "https://example.org/library"
            let sha = "0123456789abcdef0123456789abcdef01234567"
            let legacy = Package.Dependency.Requirement.revision(sha)
            let deps: [Package.Dependency] = [
                .package(url: url, branch: "main"),
                .package(url: url, revision: sha),
                .package(url: url, revision: "123abc"),
                .package(url: url, from: "1.0.0"),
                .package(url: url, exact: "1.0.0"),
                .package(url: url, "1.0.0"..<"2.0.0"),
                .package(url: url, legacy),
                .package(url: url, .branch(sha)),
                .package(path: "Local"),
            ]
            enum Local { static func package(url: String, branch: String) -> String { branch } }
            let other = Local.package(url: url, branch: "main")
            """#
        let (file, arguments) = try manifestDependencyFixture(source)
        let rule = try PackageReleaseRequirementRule(configuration: ["allow_pinned_revisions": allowPinned])
        let expected = allowPinned ? [6, 8, 13] : [6, 7, 8, 12, 13]
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == expected)
    }
}
#endif
