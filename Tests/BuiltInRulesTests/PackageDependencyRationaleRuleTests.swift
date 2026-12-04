import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PackageDependencyRationaleRuleTests {
    @Test(.temporaryDirectory)
    func reportsPinsAndConfiguredMirrors() throws {
        let source = """
            import PackageDescription
            let package = Package(name: "App", dependencies: [
                .package(url: "https://example.com/Core.git", from: "1.0.0"),
                // Waiting for the upstream fix.
                .package(url: "https://example.com/Fix.git", branch: "fix"),
                .package(url: "https://example.com/Pinned.git", revision: "abcdef"),
                .package(url: "https://example.com/Old.git", .branch("old")), // Remove after release.
                .package(url: "https://mirror.example/SDK.git", exact: "1.2.3"),
            ])
            """
        let rule = try PackageDependencyRationaleRule(configuration: [
            "review_urls": ["https://mirror.example/SDK.git"],
        ])
        #expect(try lint(source, rule: rule).compactMap(\.location.line) == [6, 8])
        #expect(try lint(source, rule: rule, name: "Feature.swift").isEmpty)
    }

    @Test(.temporaryDirectory)
    func distinguishesSectionHeadingsAndVersionedManifests() throws {
        let source = """
            import Foundation
            import PackageDescription
            let dependencies: [Package.Dependency] = [
                // MARK: - Networking
                .package(url: "https://example.com/Core.git", branch: "head"),
                /* Still required by the deployed SDK. */
                .package(url: "https://example.com/SDK.git", revision: "abcdef"),
            ]
            """
        let rule = PackageDependencyRationaleRule()
        #expect(try lint(source, rule: rule, name: "Package@swift-6.0.swift").compactMap(\.location.line) == [5])
        #expect(try lint("struct Package {}\n" + source, rule: rule).isEmpty)
    }

    private func lint(
        _ source: String, rule: PackageDependencyRationaleRule, name: String = "Package.swift"
    ) throws -> [StyleViolation] {
        let url = URL.cwd.appending(path: name, directoryHint: .notDirectory)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try rule.validate(file: #require(SwiftLintFile(path: url, isTestFile: true)))
    }
}
