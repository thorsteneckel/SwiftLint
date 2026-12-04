import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct InsecurePackageDependencyTransportTests {
    @Test(.enabled(if: !Request.disableSourceKit), arguments: ["Package.swift", "Package@swift-6.0.swift", "App.swift"])
    func checksOnlyDeclaredRemotePackageSources(named name: String) throws {
        let source = #"""
            import PackageDescription
            let url = "HTTP://example.org/library"
            let alias = url
            let deps: [Package.Dependency] = [
                .package(url: alias, from: "1.0.0"),
                .package(url: "git://example.org/library", branch: "main"),
                .package(url: "ftp://example.org/library", exact: "1.0.0"),
                .package(url: "https://example.org/library", from: "1.0.0"),
                .package(url: "ssh://example.org/library", branch: "main"),
                .package(url: "git@example.org:library.git", from: "1.0.0"),
                .package(url: "file:///local", from: "1.0.0"),
                .package(path: "/local"),
            ]
            enum Local { static func package(url: String, from: String) -> String { url } }
            let other = Local.package(url: "http://example.org/library", from: "1.0.0")
            var chosen = url
            let dynamic = Package.Dependency.package(url: chosen, from: "1.0.0")
            """#
        let (file, arguments) = try manifestDependencyFixture(source, name: name)
        let violations = InsecurePackageDependencyTransportRule().validate(file: file, compilerArguments: arguments)
        #expect(violations.compactMap(\.location.line) == (name == "App.swift" ? [] : [5, 6, 7]))
    }
}
#endif
