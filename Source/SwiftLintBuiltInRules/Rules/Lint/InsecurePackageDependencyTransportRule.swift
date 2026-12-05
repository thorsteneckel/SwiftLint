import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct InsecurePackageDependencyTransportRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "insecure_package_dependency_transport",
        name: "Insecure Package Dependency Transport",
        description: "Declare source-control package dependencies with a secure transport",
        rationale: """
            In Package.swift, a dependency such as `.package(url: "http://example.org/Library.git", from: "1.0.0")`
            declares an unencrypted transport. The rule checks literal HTTP, FTP, and Git protocol URLs passed to
            PackageDescription, including local constants. Confirm that the intended repository supports HTTPS
            or SSH before changing the declaration. Check the effective mirror and registry configuration in CI.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let manifest = ManifestPackageDependency.find(
            in: file, arguments: compilerArguments, ruleID: Self.identifier
        ) else { return [] }
        return manifest.declarations.compactMap { _, url in
            var visited = Set<Int>()
            guard let value = manifest.constants.value(of: url.expression, in: path,
                                                       arguments: compilerArguments, visited: &visited),
                  let literal = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let components = URLComponents(string: literal), let host = components.host, !host.isEmpty,
                  let scheme = components.scheme?.lowercased(), ["http", "ftp", "git"].contains(scheme) else {
                return nil
            }
            let location = Location(file: file, position: url.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}
