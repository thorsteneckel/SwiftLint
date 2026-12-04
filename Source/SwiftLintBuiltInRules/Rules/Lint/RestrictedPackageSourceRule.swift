import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RestrictedPackageSourceRule: AnalyzerRule {
    var configuration = RestrictedPackageSourceConfiguration()

    static let description = RuleDescription(
        identifier: "restricted_package_source",
        name: "Restricted Package Source",
        description: "Avoid package dependencies explicitly prohibited by the project",
        rationale: """
            List the source-control URLs, package registry IDs or local paths of disallowed packages under
            `source_urls`, `registry_ids` or `local_paths`. For example, a project that prohibits FTP clients
            can list its known FTP package sources and use `restricted_imports` for their Swift modules.

            Source-control locations match their exact spelling, so list each known mirror and transport.
            Registry IDs compare case-insensitively. Local paths resolve relative to the manifest.
            The analyzer checks PackageDescription declarations in ordinary and version-specific manifests
            and follows immutable local aliases. The package name and the scheme of its repository URL
            do not identify the application's transfer protocol.

            Configure the analyzer in `.swiftlint.yml`:

            ```yaml
            analyzer_rules:
              - restricted_package_source
            restricted_package_source:
              source_urls: ["https://example.invalid/Tools.git"]
              registry_ids: ["example.tools"]
              local_paths: ["Vendor/Tools"]
            ```

            In this `Package.swift`, the first dependency matches the configured registry ID.
            The second dependency is allowed.

            ```swift
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(name: "App", dependencies: [
                .package(id: "example.Tools", from: "1.0.0"),
                .package(id: "other.tools", from: "1.0.0"),
            ])
            ```
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let sources = configuration.sourceURLs
        let registries = Set(configuration.registryIDs.map { $0.lowercased() })
        guard !sources.isEmpty || !registries.isEmpty || !configuration.localPaths.isEmpty,
              let path = file.path, let manifest = ManifestPackageDependency.find(
                  in: file, arguments: compilerArguments, ruleID: Self.identifier, labels: ["url", "id", "path"]
              ) else { return [] }
        let directory = path.deletingLastPathComponent()
        let paths = Set(configuration.localPaths.compactMap { absolutePath($0, directory: directory) })
        return manifest.declarations.compactMap { _, argument in
            var visited = Set<Int>()
            guard let value = manifest.constants.value(of: argument.expression, in: path,
                                                       arguments: compilerArguments, visited: &visited),
                  let literal = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return nil }
            let restricted: Bool
            switch argument.label?.text {
            case "url": restricted = sources.contains(literal)
            case "id": restricted = registries.contains(literal.lowercased())
            case "path": restricted = absolutePath(literal, directory: directory).map(paths.contains) == true
            default: return nil
            }
            guard restricted else { return nil }
            let location = Location(file: file, position: argument.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func absolutePath(_ text: String, directory: URL) -> String? {
        guard !text.isEmpty else { return nil }
        return URL(fileURLWithPath: text, relativeTo: directory).standardizedFileURL.path
    }
}
