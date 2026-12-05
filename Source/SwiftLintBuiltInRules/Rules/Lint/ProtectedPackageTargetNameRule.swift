import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ProtectedPackageTargetNameRule: AnalyzerRule {
    var configuration = ProtectedPackageTargetNameConfiguration()

    static let description = RuleDescription(
        identifier: "protected_package_target_name",
        name: "Protected Package Target Name",
        description: "Avoid naming source targets after modules protected by the project's SDK policy",
        rationale: """
            Configure `protected_modules` with exact module names reserved by the consuming project, such as
            Foundation for an Apple SDK target. Package and product display names and Swift source filenames
            do not identify a target's module. Use separate configurations for differing platform policies.

            The analyzer follows immutable, statically declared manifest targets and resolves PackageDescription
            factories for regular, executable and test targets. It checks direct names that are valid module
            identifiers. The compiler handles Swift and SwiftShims. Verify transformed names, generated graphs,
            binary artifacts and aliases of external products against the target's actual build graph.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        guard !configuration.protectedModules.isEmpty, let path = file.path,
              path.lastPathComponent == "Package.swift" ||
                path.lastPathComponent.wholeMatch(of: versioned) != nil else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let source = file.syntaxTree
        guard !source.hasError, source.statements.allSatisfy({
            $0.item.is(DeclSyntax.self) && !$0.item.is(IfConfigDeclSyntax.self)
        }),
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let declarations = source.statements.compactMap { $0.item.as(VariableDeclSyntax.self) }
        var constants = FileLocalConstants()
        declarations.forEach { constants.record($0) }
        let manifest = Manifest(path: path, arguments: compilerArguments, constants: constants)
        guard let targets = manifest.targets(in: declarations) else { return [] }
        let names = targets.compactMap(manifest.name(of:))
        let groups = Dictionary(grouping: names, by: { $0.0 })
        let results: [StyleViolation] = names.compactMap { name, value in
            guard groups[name]?.count == 1, configuration.protectedModules.contains(name),
                  name != "Swift", name != "SwiftShims", name.wholeMatch(of: #/[A-Za-z_][A-Za-z_0-9]*/#) != nil
            else { return nil }
            let location = Location(file: file, position: value.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Target name '\(name)' is protected by the module policy")
        }
        guard results.isNotEmpty, StaticValues.recognizes(declarations, in: path, arguments: compilerArguments)
        else { return [] }
        return results
    }

    private final class StaticValues: SyntaxVisitor {
        private var hasDynamicCode = false
        private var references = [TokenSyntax]()

        static func recognizes(_ declarations: [VariableDeclSyntax], in path: URL, arguments: [String]) -> Bool {
            let visitor = StaticValues(viewMode: .sourceAccurate)
            for declaration in declarations {
                guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty,
                      declaration.bindings.allSatisfy({ $0.accessorBlock == nil }) else { return false }
                for binding in declaration.bindings {
                    if let expression = binding.initializer?.value {
                        visitor.walk(expression)
                    }
                }
            }
            return !visitor.hasDynamicCode && visitor.references.allSatisfy {
                ResolvedSymbolPath(at: $0, in: path, compilerArguments: arguments)?.components.first ==
                    "PackageDescription"
            }
        }

        override func visitPost(_: ClosureExprSyntax) { hasDynamicCode = true }

        override func visitPost(_: InOutExprSyntax) { hasDynamicCode = true }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let token = node.arguments.first(where: { $0.label != nil })?.label ??
                node.calledExpression.lastToken(viewMode: .sourceAccurate) {
                references.append(token)
            }
        }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id != node.id {
                references.append(node.declName.baseName)
            }
        }
    }

    private struct Manifest {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func targets(in declarations: [VariableDeclSyntax]) -> ArrayElementListSyntax? {
            for variable in declarations where variable.bindingSpecifier.tokenKind == .keyword(.let) {
                for binding in variable.bindings {
                    guard binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "package",
                          let call = value(binding.initializer?.value)?.as(FunctionCallExprSyntax.self),
                          method(of: call, owner: "Package") == "init" else { continue }
                    let targets = call.arguments.first { $0.label?.text == "targets" }
                    return value(targets?.expression)?.as(ArrayExprSyntax.self)?.elements
                }
            }
            return nil
        }

        func name(of target: ArrayElementSyntax) -> (String, ExprSyntax)? {
            guard let call = value(target.expression)?.as(FunctionCallExprSyntax.self),
                  let factory = method(of: call, owner: "Target"),
                  ["target", "executableTarget", "testTarget"].contains(factory),
                  let argument = call.arguments.first(where: { $0.label?.text == "name" }),
                  let name = value(argument.expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            else { return nil }
            return (name, argument.expression)
        }

        private func value(_ expression: ExprSyntax?) -> ExprSyntax? {
            guard let expression else { return nil }
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        private func method(of call: FunctionCallExprSyntax, owner: String) -> String? {
            guard let name = call.arguments.first(where: { $0.label?.text == "name" })?.label,
                  let symbol = ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments),
                  Array(symbol.components.dropLast()) == ["PackageDescription", owner],
                  let method = symbol.components.last?.prefix(while: { $0 != "(" }) else { return nil }
            return String(method)
        }
    }
}
