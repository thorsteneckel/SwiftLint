import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Statically declared resource roots in each manifest that may select the compiled target.
struct PackageResourceManifest {
    private let alternatives: [Target]

    init?(source: URL, module: String, includeExecutables: Bool) {
        var root = source.deletingLastPathComponent()
        while !root.appending(path: "Package.swift").isFile {
            let parent = root.deletingLastPathComponent()
            guard parent != root else { return nil }
            root = parent
        }
        guard let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        else { return nil }
        let manifests = entries.filter {
            $0.lastPathComponent == "Package.swift" ||
                $0.lastPathComponent.wholeMatch(of: #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#) != nil
        }
        let targets = manifests.compactMap { manifest -> Target? in
            guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { return nil }
            return Self.target(in: text, root: root, source: source, module: module,
                               includeExecutables: includeExecutables)
        }
        guard !targets.isEmpty, targets.count == manifests.count else { return nil }
        alternatives = targets
    }

    func declares(_ file: URL) -> Bool {
        guard file.isFile else { return false }
        let resolved = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return alternatives.allSatisfy { target in
            target.resources.contains { resolved.starts(with: $0) } &&
                !target.excluded.contains { resolved.starts(with: $0) }
        }
    }

    private struct Target {
        let resources: [[String]]
        let excluded: [[String]]
    }

    private static func target(
        in manifest: String, root: URL, source: URL, module: String, includeExecutables: Bool
    ) -> Target? {
        let tree = Parser.parse(source: manifest)
        guard let imports = PackageManifestImports(tree),
              let statement = tree.statements.filter({ !$0.item.is(ImportDeclSyntax.self) }).onlyElement,
              let variable = statement.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "let",
              let package = variable.bindings.onlyElement?.initializer?.value.as(FunctionCallExprSyntax.self)
        else { return nil }
        let name = package.calledExpression.trimmedDescription
        let unqualified = imports.modules.isSubset(of: ["PackageDescription", "Foundation", "Darwin", "Glibc"])
        guard name == "PackageDescription.Package" || (unqualified && name == "Package"),
              let targets = package.argument("targets")?.as(ArrayExprSyntax.self) else { return nil }
        for item in targets.elements {
            guard let target = item.expression.as(FunctionCallExprSyntax.self),
                  let method = target.calledExpression.as(MemberAccessExprSyntax.self), method.base == nil,
                  method.declName.baseName.text == "target" ||
                    (includeExecutables && method.declName.baseName.text == "executableTarget"),
                  let name = target.argument("name")?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  name.replacingOccurrences(of: "-", with: "_") == module else { continue }
            return paths(for: target, name: name, root: root, source: source)
        }
        return nil
    }

    private static func paths(for target: FunctionCallExprSyntax, name: String, root: URL, source: URL) -> Target? {
        var location = "Sources/" + name
        if let argument = target.argument("path") {
            guard let literal = argument.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return nil }
            location = literal
        }
        let base = root.appending(path: location).resolvingSymlinksInPath().standardizedFileURL
        guard base.pathComponents.starts(with: root.resolvingSymlinksInPath().standardizedFileURL.pathComponents),
              source.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: base.pathComponents),
              let resources = target.argument("resources")?.as(ArrayExprSyntax.self) else { return nil }
        func components(_ expression: ExprSyntax) -> [String]? {
            guard let path = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  !path.isEmpty, !path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
            let parts = base.appending(path: path).resolvingSymlinksInPath().standardizedFileURL.pathComponents
            return parts.starts(with: base.pathComponents) ? parts : nil
        }
        var excluded = [[String]]()
        if let argument = target.argument("exclude") {
            guard let list = argument.as(ArrayExprSyntax.self) else { return nil }
            excluded = list.elements.compactMap { components($0.expression) }
            guard excluded.count == list.elements.count else { return nil }
        }
        let paths = resources.elements.compactMap { resource -> [String]? in
            guard let call = resource.expression.as(FunctionCallExprSyntax.self),
                  let method = call.calledExpression.as(MemberAccessExprSyntax.self), method.base == nil,
                  ["process", "copy"].contains(method.declName.baseName.text), let first = call.arguments.first,
                  first.label == nil else { return nil }
            return components(first.expression)
        }
        return Target(resources: paths, excluded: excluded)
    }
}

private extension FunctionCallExprSyntax {
    func argument(_ label: String) -> ExprSyntax? {
        arguments.first { $0.label?.text == label }?.expression
    }
}
