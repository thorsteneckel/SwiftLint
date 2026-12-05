import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ProtectedPackageTargetNameRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyDeclaredSourceTargetsAgainstTheConfiguredPolicy() throws {
        let source = """
            import PackageDescription
            let module = "Foundation"
            let core = Target.target(name: module)
            let unused = Target.target(name: "CoreData")
            let targets: [Target] = [
                core, .testTarget(name: "UIKit"), .executableTarget(name: "CLI"),
                .binaryTarget(name: "CoreData", path: "Vendor.xcframework"),
                .target(name: "Swift"), .target(name: "SwiftShims"),
            ]
            let package = Package(name: "CoreData", products: [.library(name: "UIKit", targets: ["CLI"])],
                                  targets: targets)
            """
        let (file, arguments) = try manifestDependencyFixture(source)
        let rule = try ProtectedPackageTargetNameRule(configuration: [
            "protected_modules": ["Foundation", "UIKit", "CoreData", "Swift", "SwiftShims"],
        ])
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [3, 6])
        #expect(ProtectedPackageTargetNameRule().validate(file: file, compilerArguments: arguments).isEmpty)
        let (other, otherArguments) = try manifestDependencyFixture(source, name: "Foundation.swift")
        #expect(rule.validate(file: other, compilerArguments: otherArguments).isEmpty)
        let changed = source + "\nlet changed: Void = { core.name = \"Replacement\" }()"
        let (dynamic, updatedArguments) = try manifestDependencyFixture(changed, name: "Package@swift-6.swift")
        #expect(rule.validate(file: dynamic, compilerArguments: updatedArguments).isEmpty)
    }
}
#endif
