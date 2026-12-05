import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct TestOnlyPackageProductRule: AnalyzerRule {
    var configuration = TestOnlyPackageProductConfiguration()

    static let description = RuleDescription(
        identifier: "test_only_package_product",
        name: "Test-Only Package Product",
        description: "Keep configured test-only package products out of shipped libraries and executables",
        rationale: """
            List exact package identities and product names under `test_only_products`, for example
            `swift-snapshot-testing:SnapshotTesting`. A package can declare test tools at package scope.
            The rule follows unconditional dependencies from explicitly declared library and executable
            products through local targets. In a root package, SwiftPM also synthesizes a product for an
            executable target unless an explicit product occupies its name. List root package directories in
            `root_package_paths`, relative to the SwiftLint working directory or absolute. The default `["."]`
            treats the working directory as the root. Dependency packages and test helpers keep their own scope.

            The analyzer checks statically declared manifest arrays and immutable aliases. Verify conditional
            edges, computed manifests and dependencies inside other packages against the release build graph.

            With SwiftLint running in the package root, this `.swiftlint.yml` reserves a product for tests.

            ```yaml
            analyzer_rules: [test_only_package_product]
            test_only_package_product:
              test_only_products: ["test-tools:Support"]
              root_package_paths: ["."]
            ```

            In this `Package.swift`, the implicit executable product `Runner` depends on that product.

            ```swift
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(name: "Demo", dependencies: [.package(path: "test-tools")], targets: [
                .executableTarget(name: "Runner", dependencies: [.product(name: "Support", package: "test-tools")]),
            ])
            ```
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        guard !configuration.testOnlyProducts.isEmpty, let path = file.path,
              path.lastPathComponent == "Package.swift" ||
                path.lastPathComponent.wholeMatch(of: versioned) != nil else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let source = file.syntaxTree
        let visitor = Bindings(viewMode: .sourceAccurate)
        visitor.walk(source)
        let graph = Manifest(path: path, arguments: compilerArguments, constants: visitor.constants)
        guard let package = graph.declaration(in: source) else { return [] }
        let directory = path.deletingLastPathComponent().standardizedFileURL.path
        let isRootPackage = configuration.rootPackagePaths.contains { root in
            !root.isEmpty && URL(fileURLWithPath: root, isDirectory: true, relativeTo: .cwd).standardizedFileURL.path
                == directory
        }
        let positions = graph.testDependencies(in: package, restricted: configuration.testOnlyProducts,
                                               isRootPackage: isRootPackage)
        return positions.map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}

private extension TestOnlyPackageProductRule {
    final class Bindings: SyntaxVisitor {
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }
    }

    struct Manifest {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func declaration(in tree: SourceFileSyntax) -> FunctionCallExprSyntax? {
            guard tree.statements.allSatisfy({ $0.item.is(DeclSyntax.self) }) else { return nil }
            for item in tree.statements {
                guard let variable = item.item.as(VariableDeclSyntax.self) else { continue }
                for binding in variable.bindings {
                    let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                    guard name == "package" else { continue }
                    if let call = value(binding.initializer?.value)?.as(FunctionCallExprSyntax.self),
                       method(call, owner: ["Package"]) == "init" {
                        return call
                    }
                }
            }
            return nil
        }

        func testDependencies(
            in package: FunctionCallExprSyntax, restricted: Set<String>, isRootPackage: Bool
        ) -> [AbsolutePosition] {
            let targets = regularTargets(in: package)
            var pending = shippedTargets(in: package, implicitExecutables: isRootPackage ? targets.executables : [])
            var visited = Set<String>()
            var positions = Set<AbsolutePosition>()
            while let name = pending.popLast() {
                guard visited.insert(name).inserted, let target = targets.declarations[name] else { continue }
                for item in elements(argument("dependencies", in: target)) {
                    if let local = literal(item.expression) {
                        pending.append(local)
                        continue
                    }
                    guard let dependency = value(item.expression)?.as(FunctionCallExprSyntax.self),
                          isUnconditional(dependency),
                          let kind = method(dependency, owner: ["Target", "Dependency"]),
                          let name = literal(argument("name", in: dependency)) else { continue }
                    if ["target", "byName"].contains(kind) {
                        pending.append(name)
                    }
                    if kind == "product", let owner = literal(argument("package", in: dependency)),
                       restricted.contains(owner + ":" + name) {
                        positions.insert(item.expression.positionAfterSkippingLeadingTrivia)
                    }
                }
            }
            return positions.sorted()
        }

        private func shippedTargets(in package: FunctionCallExprSyntax, implicitExecutables: Set<String>) -> [String] {
            let declared = argument("products", in: package)
            var implicit = implicitExecutables
            if declared != nil, value(declared)?.is(ArrayExprSyntax.self) != true {
                implicit.removeAll()
            }
            var shipped = [String]()
            for item in elements(declared) {
                guard let product = value(item.expression)?.as(FunctionCallExprSyntax.self),
                      let kind = method(product, owner: ["Product"]) else {
                    implicit.removeAll()
                    continue
                }
                if let name = literal(argument("name", in: product)) {
                    implicit.remove(name)
                } else {
                    implicit.removeAll()
                }
                if ["executable", "library"].contains(kind) {
                    shipped += elements(argument("targets", in: product)).compactMap { literal($0.expression) }
                }
            }
            return shipped + implicit
        }

        private func regularTargets(in package: FunctionCallExprSyntax)
            -> (declarations: [String: FunctionCallExprSyntax], executables: Set<String>) {
            var targets = [String: FunctionCallExprSyntax]()
            var executables = Set<String>()
            var mayHaveTests = false
            for item in elements(argument("targets", in: package)) {
                guard let target = value(item.expression)?.as(FunctionCallExprSyntax.self),
                      let kind = method(target, owner: ["Target"]) else {
                    mayHaveTests = true
                    continue
                }
                if kind == "testTarget" {
                    mayHaveTests = true
                }
                guard ["target", "executableTarget"].contains(kind),
                      let name = literal(argument("name", in: target)) else { continue }
                targets[name] = target
                if kind == "executableTarget" {
                    executables.insert(name)
                }
            }
            if mayHaveTests {
                if let name = literal(argument("name", in: package)) {
                    executables.remove(name + "PackageTests")
                } else {
                    executables = executables.filter { !$0.hasSuffix("PackageTests") }
                }
            }
            return (targets, executables)
        }

        private func isUnconditional(_ dependency: FunctionCallExprSyntax) -> Bool {
            guard let condition = argument("condition", in: dependency) else { return true }
            return value(condition)?.is(NilLiteralExprSyntax.self) == true
        }

        private func value(_ expression: ExprSyntax?) -> ExprSyntax? {
            guard let expression else { return nil }
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        private func literal(_ expression: ExprSyntax?) -> String? {
            value(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }

        private func elements(_ expression: ExprSyntax?) -> ArrayElementListSyntax {
            value(expression)?.as(ArrayExprSyntax.self)?.elements ?? []
        }

        private func argument(_ name: String, in call: FunctionCallExprSyntax) -> ExprSyntax? {
            call.arguments.first { $0.label?.text == name }?.expression
        }

        private func method(_ call: FunctionCallExprSyntax, owner: [String]) -> String? {
            guard let label = call.arguments.first(where: { $0.label?.text == "name" })?.label,
                  let symbol = ResolvedSymbolPath(at: label, in: path, compilerArguments: arguments),
                  Array(symbol.components.dropLast()) == ["PackageDescription"] + owner,
                  let method = symbol.components.last?.prefix(while: { $0 != "(" }) else { return nil }
            return String(method)
        }
    }
}
