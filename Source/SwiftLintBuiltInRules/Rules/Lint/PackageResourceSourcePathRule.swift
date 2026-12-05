import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PackageResourceSourcePathRule: AnalyzerRule {
    var configuration = PackageResourceSourcePathConfiguration()

    static let description = RuleDescription(
        identifier: "package_resource_source_path",
        name: "Package Resource Source Path",
        description: "Look up this packaged resource in Bundle.module and handle a missing resource",
        rationale: """
            A path built from `#filePath` points into the checkout used to compile the package. That checkout
            may be absent on the user's machine. For files shipped by SwiftPM, use `Bundle.module` and the
            name, extension, subdirectory and localization in the built bundle. Handle a failed lookup.

            For example, a library that processes `Resources/schema.json` can use
            `Bundle.module.url(forResource: "schema", withExtension: "json")`. A directory added with
            `.copy` keeps its layout. The rule reads literal target and resource declarations from the manifest.
            Set `include_executable_targets` to check executable products that ship resources as well.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func sourceDirectory() -> URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent() }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let module = Self.resourceModule(in: compilerArguments) else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.remapsLocation, !visitor.candidates.isEmpty,
              let manifest = PackageResourceManifest(source: path, module: module,
                                                     includeExecutables: configuration.includeExecutableTargets)
        else { return [] }
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.candidates.compactMap { call, name in
            guard let url = resolver.resource(for: call), manifest.declares(url) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia))
        }
    }

    private static func resourceModule(in arguments: [String]) -> String? {
        let pairs = zip(arguments, arguments.dropFirst())
        guard arguments.contains("-DSWIFT_PACKAGE") || pairs.contains(where: { $0 == ("-D", "SWIFT_PACKAGE") }),
              !arguments.contains(where: { $0.hasPrefix("-file-prefix-map") }),
              arguments.contains(where: {
                  $0.hasSuffix("resource_bundle_accessor.swift") &&
                      URL(filePath: $0).deletingLastPathComponent().lastPathComponent == "DerivedSources" &&
                      URL(filePath: $0).lastPathComponent == "resource_bundle_accessor.swift"
              }) else { return nil }
        return pairs.first { $0.0 == "-module-name" }?.1
    }
}

private extension PackageResourceSourcePathRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [(FunctionCallExprSyntax, TokenSyntax)]()
        var constants = FileLocalConstants()
        var remapsLocation = false

        override func visitPost(_: PoundSourceLocationSyntax) {
            remapsLocation = true
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  ["appendingPathComponent", "appending"].contains(name.text) else { return }
            candidates.append((node, name))
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func resource(for candidate: FunctionCallExprSyntax) -> URL? {
            var current = ExprSyntax(candidate)
            var visited = Set<Int>()
            var steps = [String?]()
            while let expression = constants.value(of: current, in: path, arguments: arguments, visited: &visited),
                  let call = expression.as(FunctionCallExprSyntax.self) {
                if let argument = call.arguments.onlyElement, let label = argument.label,
                   ["fileURLWithPath", "filePath"].contains(label.text) {
                    guard argument.expression.as(MacroExpansionExprSyntax.self)?.macroName.text == "filePath",
                          steps.last.map({ $0 == nil }) == true,
                          matches(label, ["init(fileURLWithPath:)", "init(filePath:directoryHint:relativeTo:)"])
                    else { return nil }
                    return steps.reversed().reduce(path) { url, step in
                        step.map { url.appending(path: $0) } ?? url.deletingLastPathComponent()
                    }.standardizedFileURL
                }
                guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base
                else { return nil }
                let name = member.declName.baseName
                if call.arguments.isEmpty, name.text == "deletingLastPathComponent",
                   matches(name, ["deletingLastPathComponent()"]) {
                    steps.append(nil)
                } else if let argument = call.arguments.onlyElement,
                          ["appendingPathComponent", "appending"].contains(name.text),
                          let part = component(argument.expression),
                          matches(name, ["appendingPathComponent(_:)", "appending(path:directoryHint:)"]) {
                    steps.append(part)
                } else {
                    return nil
                }
                current = base
            }
            return nil
        }

        private func component(_ expression: ExprSyntax) -> String? {
            var visited = Set<Int>()
            let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
            guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  !text.isEmpty, !text.hasPrefix("/"), !text.utf8.contains(0) else { return nil }
            return text
        }

        private func matches(_ token: TokenSyntax, _ names: Set<String>) -> Bool {
            guard let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components,
                  symbol.count == 3, ["Foundation", "FoundationEssentials"].contains(symbol[0]) else { return false }
            return symbol[1] == "URL" && names.contains(symbol[2])
        }
    }
}
