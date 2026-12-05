import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct HardcodedTemporaryPathRule: AnalyzerRule {
    var configuration = HardcodedTemporaryPathConfiguration()

    static let description = RuleDescription(
        identifier: "hardcoded_temporary_path",
        name: "Hardcoded Temporary Path",
        description: "Use the temporary directory supplied by FileManager for application scratch files",
        rationale: """
            Foundation supplies a temporary directory appropriate for the app's environment and sandbox.
            The rule follows literal paths and locally constructed file URLs into Foundation file operations.
            Choose a unique name when concurrent work is possible. Use exclusive creation when an existing
            file must be preserved.

            List absolute paths required by an operating-system contract under `allowed_paths`.
            The rule skips sources in a Tests directory. Use a scoped rule suppression for other test fixtures.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !path.pathComponents.contains("Tests") else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.candidates.compactMap { item in
            guard let label = item.label, let raw = resolver.pathValue(item.expression),
                  let temporary = Self.temporaryPath(raw), !configuration.allowedPaths.contains(temporary),
                  resolver.isFileOperation(label) else { return nil }
            let location = Location(file: file, position: item.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private static func temporaryPath(_ raw: String) -> String? {
        guard raw.hasPrefix("/"), !raw.utf8.contains(0) else { return nil }
        let parts = raw.split(separator: "/").filter { $0 != "." }
        guard !parts.contains("..") else { return nil }
        let normalized = "/" + parts.joined(separator: "/")
        let roots = ["/tmp", "/var/tmp", "/private/tmp", "/private/var/tmp", "/usr/tmp"]
        return roots.contains { normalized == $0 || normalized.hasPrefix($0 + "/") } ? normalized : nil
    }
}

private extension HardcodedTemporaryPathRule {
    final class Visitor: SyntaxVisitor {
        private static let labels: Set<String> = [
            "at",
            "atPath",
            "to",
            "toPath",
            "toFile",
            "contentsOf",
            "contentsOfFile",
            "forReadingFrom",
            "forWritingTo",
            "forUpdating",
        ]

        var constants = FileLocalConstants()
        var candidates = [LabeledExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            for item in node.arguments where item.label.map({ Self.labels.contains($0.text) }) == true {
                candidates.append(item)
            }
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func isFileOperation(_ label: TokenSyntax) -> Bool {
            guard let parts = symbol(label) else { return false }
            let method = parts[2].prefix { $0 != "(" }
            switch parts[1] {
            case "FileManager":
                return [
                    "attributesOfItem",
                    "contentsOfDirectory",
                    "copyItem",
                    "createDirectory",
                    "createFile",
                    "fileExists",
                    "linkItem",
                    "moveItem",
                    "removeItem",
                ].contains(method)
            case "FileHandle":
                return ["init(forReadingFrom:)", "init(forWritingTo:)", "init(forUpdating:)"].contains(parts[2])
            case "Data", "String", "StringProtocol":
                return ["init(contentsOf:", "init(contentsOfFile:", "write(to:", "write(toFile:"].contains {
                    parts[2].hasPrefix($0)
                }
            default: return false
            }
        }

        func pathValue(_ expression: ExprSyntax) -> String? {
            var current = expression
            var components = [String]()
            var visited = Set<Int>()
            while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
                if let path = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                    return ([path] + components.reversed()).joined(separator: "/")
                }
                if let property = value.as(MemberAccessExprSyntax.self), let base = property.base,
                   property.declName.baseName.text == "path", let parts = symbol(property.declName.baseName),
                   parts[1] == "URL", parts[2] == "path" {
                    current = base
                    continue
                }
                guard let call = value.as(FunctionCallExprSyntax.self), let first = call.arguments.first else {
                    return nil
                }
                if let label = first.label, ["fileURLWithPath", "filePath"].contains(label.text),
                   let parts = symbol(label), parts[1] == "URL", parts[2].hasPrefix("init(" + label.text + ":"),
                   !call.arguments.contains(where: { $0.label?.text == "relativeTo" }) {
                    current = first.expression
                    continue
                }
                guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                      let parts = symbol(member.declName.baseName), parts[1] == "URL",
                      [
                          "appendingPathComponent(_:)",
                          "appendingPathComponent(_:isDirectory:)",
                          "appending(path:directoryHint:)",
                      ].contains(parts[2]), let component = literal(first.expression),
                      !component.isEmpty, !component.hasPrefix("/") else { return nil }
                components.append(component)
                current = base
            }
            return nil
        }

        private func literal(_ expression: ExprSyntax) -> String? {
            var visited = Set<Int>()
            let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
            return value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }

        private func symbol(_ token: TokenSyntax) -> [String]? {
            guard let parts = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments,
                                                 requiringSystem: true)?.components, parts.count == 3,
                  ["Foundation", "FoundationEssentials"].contains(parts[0]) else { return nil }
            return parts
        }
    }
}
