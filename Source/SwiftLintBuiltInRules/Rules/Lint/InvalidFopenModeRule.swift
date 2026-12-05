import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct InvalidFopenModeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invalid_fopen_mode",
        name: "Invalid fopen Mode",
        description: "Use a supported access mode and modifiers for the selected C library's fopen",
        rationale: """
            Darwin and glibc require r, w or a as the first byte. Some implementations silently ignore unknown
            trailing characters, so rw can unexpectedly open a read-only stream. Use + for update access and
            review whether creation, truncation or appending is intended. The analyzer resolves fopen, checks the
            actual C library's modifiers and preserves glibc encoding selectors. No access mode is automatically
            substituted because writes and creation have different effects.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            #if canImport(Darwin)
            import Darwin
            #elseif canImport(Glibc)
            import Glibc
            #endif
            func read(_ path: String) { _ = fopen(path, "rb+") }
            """.asExample(testOnWindows: false),
            """
            func fopen(_ path: String, _ mode: String) {}
            func test() { fopen("file", "read") }
            """,
        ]),
        triggeringExamples: #examples([
            """
            #if canImport(Darwin)
            import Darwin
            #elseif canImport(Glibc)
            import Glibc
            #endif
            func open(_ path: String) { _ = fopen(path, ↓"+r") }
            """.asExample(testOnWindows: false),
            """
            #if canImport(Darwin)
            import Darwin
            #elseif canImport(Glibc)
            import Glibc
            #endif
            func open(_ path: String) {
                let mode = "rw"
                _ = fopen(path, ↓mode)
            }
            """.asExample(testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.calls.compactMap { call in
            var visited = Set<Int>()
            guard let value = visitor.constants.value(of: call.argument, in: path, arguments: compilerArguments,
                                                      visited: &visited),
                  let literal = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let library = Library(call.name, path: path, arguments: compilerArguments),
                  let reason = library.problem(in: literal) else { return nil }
            let location = Location(file: file, position: call.argument.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [(name: TokenSyntax, argument: ExprSyntax)]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.arguments.count == 2, node.arguments.allSatisfy({ $0.label == nil }),
                  node.trailingClosure == nil,
                  let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  name.text == "fopen", let argument = node.arguments.last else { return }
            calls.append((name, argument.expression))
        }
    }

    enum Library {
        case darwin, glibc

        init?(_ name: TokenSyntax, path: URL, arguments: [String]) {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia.utf8Offset),
                arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
                  info["key.usr"]?.isEqualTo("c:@F@fopen") == true, let module = info["key.modulename"] as? String
            else { return nil }
            switch module.split(separator: ".").first {
            case "Darwin", "_DarwinFoundation1", "_DarwinFoundation2", "_DarwinFoundation3": self = .darwin
            case "Glibc", "SwiftGlibc": self = .glibc
            default: return nil
            }
        }

        func problem(in mode: String) -> String? {
            let scalars = mode.unicodeScalars
            let prefix = scalars.prefix { $0.value != 0 }
            guard let access = prefix.first, "rwa".unicodeScalars.contains(access) else {
                return "Begin the fopen mode with 'r', 'w' or 'a'"
            }
            if scalars.dropFirst(prefix.count).contains(where: { $0.value != 0 }) {
                return "An embedded NUL terminates the fopen mode before the remaining characters"
            }
            let flags = String(prefix.dropFirst())
            let modifiers: Substring
            if self == .glibc, let selector = flags.range(of: ",ccs=") {
                guard selector.upperBound != flags.endIndex else { return "Supply a character set after ',ccs='" }
                modifiers = flags[..<selector.lowerBound]
            } else {
                modifiers = flags[...]
            }
            if modifiers.utf8.contains(where: { "rwa".utf8.contains($0) }) {
                return "Choose one leading access mode and use '+' when both reading and writing are required"
            }
            let supported = self == .darwin ? "b+ex" : "b+cemx"
            if modifiers.utf8.allSatisfy(supported.utf8.contains) {
                return nil
            }
            return self == .darwin
                ? "This fopen modifier is unsupported on Darwin"
                : "This fopen modifier is unsupported by glibc"
        }
    }
}
