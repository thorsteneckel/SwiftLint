import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ToolchainPackageGraphRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit && SwiftVersion.current >= .sixDotOne))
    func checksUndocumentedGraphChangesAboveTheToolsMinimum() throws {
        let source = #"""
            import PackageDescription
            let package = Package(name: "App")
            #if compiler(>=6.1)
            package.targets.append(.target(name: "Core"))
            #endif
            // The new product exposes APIs available with this compiler.
            #if compiler(>=6.1)
            package.products += [.library(name: "Core", targets: ["Core"])]
            #endif
            #if compiler(>=6.0)
            package.targets.append(.target(name: "Always"))
            #endif
            #if compiler(>=6.1)
            package.dependencies += []
            #endif
            #if os(macOS)
            package.targets.append(.target(name: "Desktop"))
            #endif
            """#
        let (file, arguments) = try manifestDependencyFixture(source)
        let results = ToolchainPackageGraphRule().validate(file: file, compilerArguments: arguments)
        #expect(results.compactMap(\.location.line) == [3])
    }
}
#endif
