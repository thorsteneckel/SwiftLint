import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PackageReleaseRequirementRule: AnalyzerRule {
    var configuration = PackageReleaseRequirementConfiguration()

    static let description = RuleDescription(
        identifier: "package_release_requirement",
        name: "Package Release Requirement",
        description: "Use a version or version range for source-control dependencies in release manifests",
        rationale: """
            Enable this analyzer for release manifests that require semantic versions. A `branch:` or `revision:`
            requirement can bypass a package's published releases. The rule also recognizes the older
            `.branch(_:)` and `.revision(_:)` requirement factories. If the project allows exact commit pins,
            set `allow_pinned_revisions` to accept a literal full-length Git object ID. A branch name remains
            a branch even when it looks like an object ID.

            For example, `.package(url: repository, from: "1.2.0")` declares a version range. To verify the
            actual resolved commits, inspect the package graph and Package.resolved in the release build.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let manifest = ManifestPackageDependency.find(
            in: file, arguments: compilerArguments, ruleID: Self.identifier
        ) else { return [] }
        let resolver = Requirements(path: path, arguments: compilerArguments, constants: manifest.constants)
        return manifest.declarations.compactMap { call, _ in
            guard let item = resolver.requirement(in: call) else { return nil }
            if item.isRevision, configuration.allowPinnedRevisions {
                guard let value = resolver.value(of: item.value)?.as(StringLiteralExprSyntax.self),
                      let literal = value.representedLiteralValue,
                      literal.wholeMatch(of: #/(?:[A-Fa-f0-9]{40}|[A-Fa-f0-9]{64})/#) == nil else { return nil }
            }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: item.position))
        }
    }
}

private extension PackageReleaseRequirementRule {
    typealias Requirement = (isRevision: Bool, value: ExprSyntax, position: AbsolutePosition)

    struct Requirements {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        private static func factory(_ name: String) -> [String] {
            ["PackageDescription", "Package", "Dependency", "Requirement", name + "(_:)"]
        }

        func value(of expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        func requirement(in call: FunctionCallExprSyntax) -> Requirement? {
            for item in call.arguments {
                let position = item.positionAfterSkippingLeadingTrivia
                if let label = item.label, ["branch", "revision"].contains(label.text) {
                    return (label.text == "revision", item.expression, position)
                }
                guard item.label == nil, let factory = value(of: item.expression)?.as(FunctionCallExprSyntax.self),
                      let method = factory.calledExpression.lastToken(viewMode: .sourceAccurate),
                      ["branch", "revision"].contains(method.text), let ref = factory.arguments.onlyElement,
                      let symbol = ResolvedSymbolPath(at: method, in: path, compilerArguments: arguments),
                      symbol.components == Self.factory(method.text) else { continue }
                return (method.text == "revision", ref.expression, position)
            }
            return nil
        }
    }
}
