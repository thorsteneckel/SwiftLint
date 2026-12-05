import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ModuleAliasConventionRuleTests {
    private let policy: [String: Any] = [
        "package": "vendor-sdk",
        "product": "SDK",
        "module": "Core",
        "allowed_names": ["SharedCore", "VendorCore"],
    ]

    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyDeclaredAliasesOfTheConfiguredDependency() throws {
        let source = #"""
            import PackageDescription
            let targets: [Target.Dependency] = [
                .product(name: "SDK", package: "vendor-sdk", moduleAliases: ["Core": "Other", "UI": "VendorUI"]),
                .product(name: "SDK", package: "vendor-sdk", moduleAliases: ["Core": "SharedCore"]),
                .product(name: "SDK", package: "vendor-sdk", moduleAliases: ["Core": "VendorCore"]),
                .product(name: "Utilities", package: "vendor-sdk", moduleAliases: ["Core": "Other"]),
                .product(name: "SDK", package: "other-vendor", moduleAliases: ["Core": "Other"]),
                .product(name: "SDK", package: "vendor-sdk"),
            ]
            """#
        let rule = try ModuleAliasConventionRule(configuration: ["module_aliases": [policy]])
        for name in ["Package.swift", "Package@swift-6.0.swift", "Sources.swift"] {
            let (file, arguments) = try manifestDependencyFixture(source, name: name)
            let violations = rule.validate(file: file, compilerArguments: arguments)
            #expect(violations.compactMap(\.location.line) == (name == "Sources.swift" ? [] : [3]))
            #expect(ModuleAliasConventionRule().validate(file: file, compilerArguments: arguments).isEmpty)
        }
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func skipsLookalikesAndComputedNames() throws {
        let source = #"""
            import PackageDescription
            struct Local {
                static func product(name: String, package: String, moduleAliases: [String: String]) -> Self { Self() }
            }
            let local = Local.product(name: "SDK", package: "vendor-sdk", moduleAliases: ["Core": "Other"])
            let alias = "Other"
            let dep = Target.Dependency.product(name: "SDK", package: "vendor-sdk", moduleAliases: ["Core": alias])
            """#
        let (file, arguments) = try manifestDependencyFixture(source)
        let rule = try ModuleAliasConventionRule(configuration: ["module_aliases": [policy]])
        #expect(rule.validate(file: file, compilerArguments: arguments).isEmpty)
    }

    @Test
    func rejectsAnEmptyAllowlist() {
        var invalid = policy
        invalid["allowed_names"] = [String]()
        #expect(throws: (any Error).self) {
            try ModuleAliasConventionRule(configuration: ["module_aliases": [invalid]])
        }
    }
}
#endif
