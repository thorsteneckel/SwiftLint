import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct PackageResourceSourcePathRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit), .temporaryDirectory)
    func resolvesPackagedFilesFromTheCompiledSource() throws {
        let target = URL.cwd.appending(path: "Sources/Feature", directoryHint: .isDirectory)
        let resources = target.appending(path: "Resources", directoryHint: .isDirectory)
        let derived = URL.cwd.appending(path: "DerivedSources", directoryHint: .isDirectory)
        for directory in [resources, derived] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let source = target.appending(path: "Lookup.swift")
        let accessor = derived.appending(path: "resource_bundle_accessor.swift")
        try Data().write(to: accessor)
        for name in ["schema.json", "ignored.json"] {
            try Data().write(to: resources.appending(path: name))
        }
        try Data().write(to: target.appending(path: "neighbor.json"))
        let manifest = """
            import PackageDescription
            let package = Package(name: "App", targets: [
                .target(name: "Feature", exclude: ["Resources/ignored.json"], resources: [.process("Resources")]),
            ])
            """
        try manifest.write(to: URL.cwd.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
        let code = """
            import Foundation
            func check(_ input: String) {
                let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                _ = folder.appendingPathComponent("Resources/schema.json")
                _ = folder.appendingPathComponent("Resources/ignored.json")
                _ = folder.appendingPathComponent("neighbor.json")
                _ = folder.appendingPathComponent(input)
                _ = URL(fileURLWithPath: input).appendingPathComponent("Resources/schema.json")
            }
            """
        try code.write(to: source, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: source, isTestFile: true))
        let rule = PackageResourceSourcePathRule()
        let args = ["-module-name", "Feature", "-sdk", sdkPath(), source.filepath, "-DSWIFT_PACKAGE"]
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        let compiled = args + [accessor.filepath]
        let findings = rule.validate(file: file, compilerArguments: compiled)
        #expect(findings.compactMap(\.location.line) == [4])

        let alternative = manifest.replacingOccurrences(of: ".target(", with: ".testTarget(")
        try alternative.write(to: URL.cwd.appending(path: "Package@swift-6.swift"), atomically: true, encoding: .utf8)
        #expect(rule.validate(file: file, compilerArguments: compiled).isEmpty)
    }

    @Test(.temporaryDirectory)
    func includesExecutablesOnlyWhenConfigured() throws {
        let root = URL.cwd
        let folder = root.appending(path: "Tools", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let resource = folder.appending(path: "list.txt")
        try Data().write(to: resource)
        let manifest = """
            import PackageDescription
            let package = Package(name: "App", targets: [
                .executableTarget(name: "Tool", path: "Tools", resources: [.copy("list.txt")]),
            ])
            """
        try manifest.write(to: root.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
        let source = folder.appending(path: "main.swift")
        try Data().write(to: source)
        #expect(PackageResourceManifest(source: source, module: "Tool", includeExecutables: false) == nil)
        let selected = try #require(PackageResourceManifest(source: source, module: "Tool", includeExecutables: true))
        #expect(selected.declares(resource))
    }
}
