import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct StaticPackageMetadataRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyContiguousStaticAssignments() throws {
        let source = #"""
            import PackageDescription
            let package = Package(name: "App")
            package.platforms = [.macOS(.v13)]
            package.products = [.library(name: "Core", targets: ["Core"])]
            package.targets = [.target(name: "Core")]
            let packages: [Package.Dependency] = []
            package.dependencies = packages
            """#
        let (file, arguments) = try manifestDependencyFixture(source)
        let rule = StaticPackageMetadataRule()
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [3, 4, 5])

        let dynamic = #"""
            import PackageDescription
            let name = "Core"
            let package = Package(name: "App")
            package.targets = [.target(name: name)]
            #if os(macOS)
            package.platforms = [.macOS(.v13)]
            #endif
            """#
        let (variant, variantArguments) = try manifestDependencyFixture(dynamic, name: "Package@swift-6.swift")
        #expect(rule.validate(file: variant, compilerArguments: variantArguments).isEmpty)
    }
}
#endif
