import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FilePermissionAPIRule: AnalyzerRule {
    var configuration = FilePermissionAPIConfiguration()

    static let description = RuleDescription(
        identifier: "file_permission_api",
        name: "File Permission API",
        description: "Pass a numeric permission value to Foundation and use the project's configured chmod policy",
        rationale: """
            Foundation's posixPermissions attribute expects an NSNumber. FilePermissions is a Swift option set,
            and an attribute dictionary accepting Any can hide a missing conversion to rawValue. An array of
            FilePermissions must first be combined into an option set.

            In an Apple target using System, set prefer_typed_chmod in a nested configuration to request named
            FilePermissions for path-based chmod calls with octal access bits. The call still acts on the same
            path and retains its errno behavior. Descriptor-based, link-specific and shared POSIX code can keep
            their existing APIs.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            import System
            func update(_ path: String, _ mode: FilePermissions) throws {
                try FileManager.default.setAttributes([.posixPermissions: mode.rawValue], ofItemAtPath: path)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            import System
            func update(_ path: String, _ mode: FilePermissions) throws {
                try FileManager.default.setAttributes([.posixPermissions: ↓mode], ofItemAtPath: path)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree else { return [] }
        let preferTypedChmod = configuration.preferTypedChmod
        guard tree.tokens(viewMode: .sourceAccurate).contains(where: {
            $0.text == "posixPermissions" || (preferTypedChmod && $0.text == "chmod")
        }) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        let arguments = POSIXPermissionArgument.find(in: tree, at: path, arguments: compilerArguments) { expression in
            Self.foundationIssue(expression, types: types) != nil ||
                (preferTypedChmod && expression.is(IntegerLiteralExprSyntax.self))
        }
        return arguments.compactMap { argument in
            let expression = argument.expression
            let reason: String
            if argument.operation == "chmod", preferTypedChmod,
               let literal = expression.as(IntegerLiteralExprSyntax.self),
               let spelling = PermissionAccessBits(literal)?.verifiedSpelling(bytes: bytes, path: path,
                                                                              arguments: compilerArguments) {
                reason = "Use \(spelling) to express this layer's chmod access bits"
            } else if ["setAttributes", "createFile", "createDirectory"].contains(argument.operation),
                      let issue = Self.foundationIssue(expression, types: types) {
                reason = issue
            } else {
                return nil
            }
            let location = Location(file: file, position: expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private static func foundationIssue(_ expression: ExprSyntax, types: SourceKitExpressionTypes) -> String? {
        var value = expression
        while let cast = value.as(AsExprSyntax.self), cast.type.trimmedDescription == "Any" {
            value = cast.expression
        }
        switch types[value] {
        case "System.FilePermissions":
            return "Pass the numeric rawValue of FilePermissions to Foundation's posixPermissions attribute"
        case "Swift.Array<System.FilePermissions>":
            return "Combine the access bits into FilePermissions and pass its rawValue to posixPermissions"
        default:
            return nil
        }
    }
}

private struct PermissionAccessBits {
    let literal: IntegerLiteralExprSyntax
    let bits: Int

    init?(_ literal: IntegerLiteralExprSyntax) {
        let digits = literal.literal.text.replacingOccurrences(of: "_", with: "")
        guard digits.hasPrefix("0o"), let bits = Int(digits.dropFirst(2), radix: 8), bits <= 0o777 else { return nil }
        self.literal = literal
        self.bits = bits
    }

    private var spelling: String {
        let names = ["owner", "group", "other"].enumerated().compactMap { index, prefix -> String? in
            let triad = (bits >> (6 - index * 3)) & 7
            guard triad != 0 else { return nil }
            let suffix = [(4, "Read"), (2, "Write"), (1, "Execute")].compactMap { bit, name in
                triad & bit == 0 ? nil : name
            }.joined()
            return prefix + suffix
        }
        if let name = names.onlyElement {
            return "System.FilePermissions.\(name).rawValue"
        }
        if names.isEmpty {
            return "System.FilePermissions().rawValue"
        }
        let options = names.map { ".\($0)" }.joined(separator: ", ")
        return "([\(options)] as System.FilePermissions).rawValue"
    }

    func verifiedSpelling(bytes: [UInt8], path: URL, arguments: [String]) -> String? {
        let start = literal.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = literal.endPositionBeforeTrailingTrivia.utf8Offset
        let replacement = spelling
        let item = Parser.parse(source: replacement).statements.onlyElement?.item
        guard end <= bytes.count, let parsed = item?.as(MemberAccessExprSyntax.self) else { return nil }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return nil }
        let member = parsed.detached.with(\.leadingTrivia, .spaces(start))
        let verified = SourceKitEditorPreview.verify(
            source, replacing: path, compilerArguments: arguments
        ) { url, args in
            let types = SourceKitExpressionTypes(file: url, compilerArguments: args)
            guard let base = member.base, types[base] == "System.FilePermissions", types[member] == "Swift.UInt16"
            else { return false }
            return member.declName.baseName.refersToSystemSymbol(
                named: "rawValue", inModules: ["System"], in: url, compilerArguments: args
            )
        }
        return verified ? replacement : nil
    }
}
