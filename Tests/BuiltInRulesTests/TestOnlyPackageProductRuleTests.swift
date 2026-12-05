import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct TestOnlyPackageProductRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func followsReachableUnconditionalEdges() throws {
        let source = #"""
            import PackageDescription
            let product = Target.Dependency.product(name: "Support", package: "test-tools")
            let sameName = Target.Dependency.product(name: "Support", package: "runtime")
            let graph: [Target] = [
                .target(name: "App", dependencies: [
                    product,
                    "Library", sameName,
                ]),
                .target(name: "Library", dependencies: [
                    .product(name: "Support", package: "test-tools", condition: nil),
                    .product(name: "Support", package: "test-tools", condition: .when(platforms: [.linux])),
                ]),
                .target(name: "TestHelper", dependencies: [product]),
                .testTarget(name: "Tests", dependencies: ["TestHelper"]),
            ]
            let package = Package(
                name: "App", products: [.library(name: "App", targets: ["App"])],
                dependencies: [.package(path: "test-tools"), .package(path: "runtime")], targets: graph
            )
            """#
        let (file, arguments) = try manifestDependencyFixture(source)
        let rule = try TestOnlyPackageProductRule(configuration: ["test_only_products": ["test-tools:Support"]])
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [6, 10])
        #expect(TestOnlyPackageProductRule().validate(file: file, compilerArguments: arguments).isEmpty)

        let changed = source + "\npackage.products = []"
        let (mutated, updatedArguments) = try manifestDependencyFixture(changed, name: "Package@swift-6.swift")
        #expect(rule.validate(file: mutated, compilerArguments: updatedArguments).isEmpty)
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func includesImplicitRootExecutablesUnlessTheirProductNameIsTaken() throws {
        let source = #"""
            import PackageDescription
            let targets: [Target] = [
                .executableTarget(name: "Runner", dependencies: [
                    .product(name: "Support", package: "test-tools"),
                ]),
                .target(name: "Library"),
                .testTarget(name: "Tests", dependencies: [
                    .product(name: "Support", package: "test-tools"),
                ]),
            ]
            let package = Package(name: "Demo", products: [],
                                  dependencies: [.package(path: "test-tools")], targets: targets)
            """#
        let rule = try TestOnlyPackageProductRule(configuration: ["test_only_products": ["test-tools:Support"]])
        let library = #".library(name: "Runner", targets: ["Library"])"#
        let executable = #".executable(name: "PublicRunner", targets: ["Runner"])"#
        for (products, expected) in [("", [4]), (library, []), (executable, [4])] {
            let code = source.replacingOccurrences(of: "products: []", with: "products: [" + products + "]")
            let (file, arguments) = try manifestDependencyFixture(code)
            #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == expected)
        }
        let colliding = source.replacingOccurrences(of: "Runner", with: "DemoPackageTests")
        let (collision, inputs) = try manifestDependencyFixture(colliding, name: "Package@swift-6.0.swift")
        #expect(rule.validate(file: collision, compilerArguments: inputs).isEmpty)

        let dependency = try TestOnlyPackageProductRule(configuration: [
            "test_only_products": ["test-tools:Support"],
            "root_package_paths": ["AnotherPackage"],
        ])
        let (file, arguments) = try manifestDependencyFixture(source, name: "Package@swift-6.swift")
        #expect(dependency.validate(file: file, compilerArguments: arguments).isEmpty)
    }
}
#endif
