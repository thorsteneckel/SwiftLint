import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RestrictedPackageSourceRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit), arguments: ["Package.swift", "Package@swift-6.0.swift", "App.swift"])
    func checksConfiguredPackageIdentities(named name: String) throws {
        let source = #"""
            import PackageDescription
            let source = "https://example.invalid/Tools.git"
            let packages: [Package.Dependency] = [
                .package(url: source, from: "1.0.0"),
                .package(id: "example.Tools", exact: "1.0.0"),
                .package(path: "./Vendor/Tools"),
                .package(url: "https://other.invalid/Tools.git", from: "1.0.0"),
                .package(id: "other.Tools", from: "1.0.0"),
                .package(path: "Allowed/Tools"),
            ]
            """#
        let (file, arguments) = try manifestDependencyFixture(source, name: name)
        let settings = [
            "source_urls": ["https://example.invalid/Tools.git"],
            "registry_ids": ["example.tools"],
            "local_paths": ["Vendor/Tools"],
        ]
        let rule = try RestrictedPackageSourceRule(configuration: settings)
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line)
            == (name == "App.swift" ? [] : [4, 5, 6]))
    }
}
#endif
