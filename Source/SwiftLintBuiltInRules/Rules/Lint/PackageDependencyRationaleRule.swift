import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PackageDependencyRationaleRule: Rule {
    var configuration = PackageDependencyRationaleConfiguration()

    static let description = RuleDescription(
        identifier: "package_dependency_rationale",
        name: "Package Dependency Rationale",
        description: "Document why this package dependency needs a branch, revision, or project-specific source",
        rationale: """
            A branch or revision can be necessary while waiting for an upstream fix. A short comment on
            the dependency can tell maintainers when they can return to a release. For example:

            ```swift
            dependencies: [
                // Switch to the next release after the macOS fix ships.
                .package(url: "https://example.com/Library.git", branch: "macos-fix"),
            ]
            ```

            The rule checks directly written dependency arrays in Package.swift and version-specific manifests.
            It accepts a comment above the dependency or on the same line. Add exact URL spellings to
            `review_urls` to also request a rationale for a known fork or private mirror.
            Ordinary release requirements only need a comment when their source is configured.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )
}

private extension PackageDependencyRationaleRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
            guard let name = file.path?.lastPathComponent,
                  name == "Package.swift" || name.wholeMatch(of: versioned) != nil,
                  let imports = PackageManifestImports(node) else { return .skipChildren }
            let unqualified = imports.modules.isSubset(of: ["PackageDescription", "Foundation", "Darwin", "Glibc"])
            for item in node.statements {
                guard let variable = item.item.as(VariableDeclSyntax.self) else { continue }
                for binding in variable.bindings {
                    if let array = dependencies(in: binding, allowUnqualified: unqualified) {
                        check(array)
                    }
                }
            }
            return .skipChildren
        }

        private func dependencies(in binding: PatternBindingSyntax, allowUnqualified: Bool) -> ArrayExprSyntax? {
            guard let value = binding.initializer?.value else { return nil }
            if let type = binding.typeAnnotation?.type.as(ArrayTypeSyntax.self)?.element.trimmedDescription,
               type == "PackageDescription.Package.Dependency" || (allowUnqualified && type == "Package.Dependency") {
                return value.as(ArrayExprSyntax.self)
            }
            guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil else { return nil }
            let callee = call.calledExpression.trimmedDescription
            guard callee == "PackageDescription.Package" || (allowUnqualified && callee == "Package")
            else { return nil }
            return call.arguments.first { $0.label?.text == "dependencies" }?.expression.as(ArrayExprSyntax.self)
        }

        private func check(_ array: ArrayExprSyntax) {
            let bases: [String?] = [nil, "Package.Dependency", "PackageDescription.Package.Dependency"]
            for element in array.elements {
                guard let call = element.expression.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "package", member.declName.argumentNames == nil,
                      bases.contains(member.base?.trimmedDescription),
                      let url = call.arguments.first(where: { $0.label?.text == "url" }),
                      needsComment(call, url: url.expression),
                      !hasComment(in: element.leadingTrivia.reversed(), newlinesAllowed: 1),
                      !hasComment(in: element.trailingTrivia, newlinesAllowed: 0) else { continue }
                violations.append(member.declName.baseName.positionAfterSkippingLeadingTrivia)
            }
        }

        private func needsComment(_ call: FunctionCallExprSyntax, url: ExprSyntax) -> Bool {
            if let value = url.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
               configuration.reviewURLs.contains(value) {
                return true
            }
            return call.arguments.contains { argument in
                if let label = argument.label {
                    return ["branch", "revision"].contains(label.text)
                }
                guard let requirement = argument.expression.as(FunctionCallExprSyntax.self),
                      let member = requirement.calledExpression.as(MemberAccessExprSyntax.self),
                      member.base == nil, requirement.arguments.count == 1 else { return false }
                return ["branch", "revision"].contains(member.declName.baseName.text)
            }
        }

        private func hasComment(in trivia: some Sequence<TriviaPiece>, newlinesAllowed: Int) -> Bool {
            var newlines = 0
            for piece in trivia {
                switch piece {
                case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                    newlines += count
                    if newlines > newlinesAllowed {
                        return false
                    }
                case let .lineComment(text), let .blockComment(text),
                     let .docLineComment(text), let .docBlockComment(text):
                    let body = text.trimmingCharacters(in: .init(charactersIn: "/* \t\r\n")).lowercased()
                    if !["swiftlint:", "swiftformat:", "swift-tools-version:", "mark:"].contains(where: body.hasPrefix),
                       body.contains(where: { $0.isLetter || $0.isNumber }) {
                        return true
                    }
                default: continue
                }
            }
            return false
        }
    }
}
