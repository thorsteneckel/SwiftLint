import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SyntaxKindGroupRule: AnalyzerRule {
    var configuration = SyntaxKindGroupConfiguration()

    static let description = RuleDescription(
        identifier: "syntax_kind_group",
        name: "Syntax Kind Group",
        description: "Use a named SwiftSyntax category when it matches every listed kind",
        rationale: """
            Configure `adopt_groups` with the categories that should include future members, such as
            `PatternSyntax` or `StmtSyntax`. To keep a deliberately closed list across upgrades, leave
            its group out of the configuration.

            The rule checks array membership against a `Syntax` node's kind. It compares the list
            with the actual cast initializer in the client's SwiftSyntax source, including missing
            and experimental nodes. It needs source-location metadata for that module and skips
            binary-only dependencies when the compiler cannot identify the implementation.
            """,
        kind: .idiomatic,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.adoptGroups.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.lists.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        var layouts = [String: Set<String>]()
        return visitor.lists.compactMap { list -> StyleViolation? in
            let names = Set(list.cases.map(\.text))
            guard names.count == list.cases.count,
                  let group = configuration.adoptGroups.first(where: { names.contains("missing" + $0.dropLast(6)) }),
                  list.isStandard(in: path, arguments: compilerArguments),
                  list.verified(group, file: file, path: path, arguments: compilerArguments, layouts: &layouts)
            else { return nil }
            let reason = "Use `\(list.receiver.text).is(\(group).self)` to match this SwiftSyntax category"
            let location = Location(file: file, position: list.contains.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct List {
        let call: FunctionCallExprSyntax
        let contains: TokenSyntax
        let receiver: TokenSyntax
        let kind: TokenSyntax
        let cases: [TokenSyntax]

        init?(_ call: FunctionCallExprSyntax) {
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "contains", let array = member.base?.as(ArrayExprSyntax.self),
                  let argument = call.arguments.onlyElement, argument.label == nil,
                  let kind = argument.expression.as(MemberAccessExprSyntax.self), kind.declName.baseName.text == "kind",
                  let base = kind.base?.as(DeclReferenceExprSyntax.self) else { return nil }
            let cases = array.elements.compactMap { element -> TokenSyntax? in
                guard let entry = element.expression.as(MemberAccessExprSyntax.self), entry.base == nil,
                      entry.declName.argumentNames == nil else { return nil }
                return entry.declName.baseName
            }
            guard cases.count == array.elements.count, !cases.isEmpty else { return nil }
            self.call = call
            contains = member.declName.baseName
            receiver = base.baseName
            self.kind = kind.declName.baseName
            self.cases = cases
        }

        func isStandard(in path: URL, arguments: [String]) -> Bool {
            let member = ResolvedSymbolPath(at: contains, in: path, compilerArguments: arguments)
            let property = ResolvedSymbolPath(at: kind, in: path, compilerArguments: arguments)
            guard member?.components == ["Swift", "Array", "contains(_:)"],
                  property?.components == ["SwiftSyntax", "Syntax", "kind"] else { return false }
            return cases.allSatisfy { token in
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia),
                    arguments: arguments
                )
                guard let response = try? request.sendIfNotDisabled() else { return false }
                return response["key.modulename"]?.isEqualTo("SwiftSyntax") == true &&
                    response["key.kind"]?.isEqualTo("source.lang.swift.ref.enumelement") == true
            }
        }

        func verified(
            _ group: String,
            file: SwiftLintFile,
            path: URL,
            arguments: [String],
            layouts: inout [String: Set<String>]
        ) -> Bool {
            let names = Set(cases.map(\.text))
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = call.endPositionBeforeTrailingTrivia.utf8Offset
            let prefix = receiver.text + ".is(SwiftSyntax."
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: (prefix + group + ".self)").utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: source)
            let methodPosition = AbsolutePosition(utf8Offset: start + receiver.text.utf8.count + 1)
            guard let method = tree.token(at: methodPosition) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let predicate = ResolvedSymbolPath(at: method, in: virtual, compilerArguments: inputs)
                guard predicate?.components == ["SwiftSyntax", "Syntax", "is(_:)"] else { return false }
                if let known = layouts[group] {
                    return known == names
                }
                let offset = ByteCount(start + prefix.utf8.count)
                guard let known = SyntaxKindGroupLayout.members(of: group, at: offset, in: virtual,
                                                                contents: source, arguments: inputs)
                else { return false }
                layouts[group] = known
                return known == names
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var lists = [List]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let list = List(node) {
                lists.append(list)
            }
        }
    }
}
