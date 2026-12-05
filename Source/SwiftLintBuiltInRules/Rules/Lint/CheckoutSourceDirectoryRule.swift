import Foundation
import SwiftLintCore
import SwiftSyntax

struct CheckoutSourceDirectoryRule: AnalyzerRule {
    var configuration = CheckoutSourceDirectoryConfiguration()

    static let description = RuleDescription(
        identifier: "checkout_source_directory",
        name: "Checkout Source Directory",
        description: "Use the parent of a file URL built from #filePath to locate this checkout directory",
        rationale: """
            Tests and development tools sometimes need files from the checkout where they were compiled.
            Use `URL(fileURLWithPath: #filePath).deletingLastPathComponent()` to get the containing directory.
            `#fileID` identifies the module and file. The value of `#file` depends on the Swift language mode.
            A Foundation URL also keeps a filesystem path separate from its textual representation.

            The rule checks modules ending in `Tests` that import XCTest or Testing. Add checkout-dependent
            tool or plugin module names to `checkout_modules`. Use the module's resource bundle for
            files shipped with a Swift package.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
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
        let pairs = zip(compilerArguments, compilerArguments.dropFirst())
        guard let module = pairs.first(where: { $0.0 == "-module-name" })?.1,
              !compilerArguments.contains(where: { $0.hasPrefix("-file-prefix-map") }) else { return [] }
        let isTest = module.hasSuffix("Tests") && file.syntaxTree.statements.contains {
            guard let item = $0.item.as(ImportDeclSyntax.self) else { return false }
            return ["XCTest", "Testing"].contains(item.path.trimmedDescription)
        }
        guard isTest || configuration.checkoutModules.contains(module),
              let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.remapsLocation else { return [] }
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.members.compactMap { member in
            guard resolver.sourceMacro(for: member) != nil else { return nil }
            let name = member.declName.baseName
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia))
        }
    }
}

private extension CheckoutSourceDirectoryRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var members = [MemberAccessExprSyntax]()
        var remapsLocation = false

        override func visitPost(_: PoundSourceLocationSyntax) {
            remapsLocation = true
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if node.declName.baseName.text == "deletingLastPathComponent" {
                members.append(node)
            }
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func sourceMacro(for member: MemberAccessExprSyntax) -> TokenSyntax? {
            guard let base = member.base else { return nil }
            var visited = Set<Int>()
            guard let value = unwrapped(base, visited: &visited) else { return nil }
            let name = member.declName.baseName
            if let cast = value.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil,
               matches(name, owner: "NSString", names: ["deletingLastPathComponent"]) {
                return macro(in: cast.expression, visited: &visited)
            }
            guard let call = value.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
                  let label = item.label, let macro = macro(in: item.expression, visited: &visited)
            else { return nil }
            if label.text == "string", matches(label, owner: "NSString", names: ["init(string:)"]),
               matches(name, owner: "NSString", names: ["deletingLastPathComponent"]) {
                return macro
            }
            guard ["fileURLWithPath", "filePath"].contains(label.text), macro.text != "filePath",
                  member.parent?.as(FunctionCallExprSyntax.self)?.arguments.isEmpty == true,
                  matches(label, owner: "URL",
                          names: ["init(fileURLWithPath:)", "init(filePath:directoryHint:relativeTo:)"]),
                  matches(name, owner: "URL", names: ["deletingLastPathComponent()"]) else { return nil }
            return macro
        }

        private func macro(in expression: ExprSyntax, visited: inout Set<Int>) -> TokenSyntax? {
            guard let macro = unwrapped(expression, visited: &visited)?.as(MacroExpansionExprSyntax.self),
                  ["file", "fileID", "filePath"].contains(macro.macroName.text) else { return nil }
            return macro.macroName
        }

        private func unwrapped(_ expression: ExprSyntax, visited: inout Set<Int>) -> ExprSyntax? {
            var current = expression
            while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
                guard let tuple = value.as(TupleExprSyntax.self), let item = tuple.elements.onlyElement,
                      item.label == nil, item.trailingComma == nil else { return value }
                current = item.expression
            }
            return nil
        }

        private func matches(_ token: TokenSyntax, owner: String, names: Set<String>) -> Bool {
            guard let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components,
                  symbol.count == 3, ["Foundation", "FoundationEssentials"].contains(symbol[0]) else { return false }
            return symbol[1] == owner && names.contains(symbol[2])
        }
    }
}
