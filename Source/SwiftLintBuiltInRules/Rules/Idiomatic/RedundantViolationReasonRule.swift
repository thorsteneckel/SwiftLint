import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RedundantViolationReasonRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_violation_reason",
        name: "Redundant Violation Reason",
        description: "Omit an explicit violation reason when the initializer already provides it",
        rationale: """
            SwiftLintCore's `StyleViolation` uses the supplied rule's description when its reason is nil.
            Keep a reason with additional context, localization, or text taken from a different rule.
            The analyzer checks the selected initializer again after omitting the argument.

            For an explicit description or a matching string literal, the analyzer verifies the defaulting
            assignment in the compiler-located SwiftLintCore source. An explicitly nil argument can also
            be omitted from `ReasonedRuleViolation` when the selected initializer defaults it to nil.
            """,
        kind: .idiomatic,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        var fallbacks = [String: Bool]()
        return visitor.calls.compactMap { call in
            guard let initializer = call.initializer(in: path, arguments: compilerArguments),
                  let identity = initializer["key.usr"] as? String,
                  let signature = initializer["key.annotated_decl"] as? String,
                  signature.contains("reason: <Type usr=\"s:SS\">String</Type>? = nil") else { return nil }
            if !call.reason.expression.is(NilLiteralExprSyntax.self) {
                guard let metadata = call.metadata,
                      call.isDefault(metadata, constants: visitor.constants, path: path, arguments: compilerArguments),
                      Self.usesDescription(initializer, cache: &fallbacks) else { return nil }
            }
            guard call.retainsInitializer(identity, in: file, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Omit the reason argument to use the same SwiftLintCore default"
            let location = Location(file: file, position: call.reason.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private typealias Info = [String: any SourceKitRepresentable]

    private static func usesDescription(_ info: Info, cache: inout [String: Bool]) -> Bool {
        guard let file = info["key.filepath"] as? String, let offset = info["key.offset"] as? Int64,
              file.hasSuffix(".swift"), offset >= 0 else { return false }
        let key = file + "#" + String(offset)
        if let result = cache[key] {
            return result
        }
        let source = try? String(contentsOf: URL(fileURLWithPath: file), encoding: .utf8)
        let token = source.flatMap { Parser.parse(source: $0).token(at: AbsolutePosition(utf8Offset: Int(offset))) }
        let body = token?.parent?.as(InitializerDeclSyntax.self)?.body
        let expected = ["self", ".", "reason", "=", "reason", "??", "ruleDescription", ".", "description"]
        let matching = body?.statements.filter { $0.item.tokens(viewMode: .sourceAccurate).map(\.text) == expected }
        let tokens = body.map { $0.tokens(viewMode: .sourceAccurate).map(\.text) } ?? []
        let assignments = tokens.indices.filter { index in
            tokens[index...].starts(with: ["self", ".", "reason", "="]) || tokens[index...].starts(with: ["self", "="])
        }
        let inputs = tokens.indices.filter { tokens[$0] == "reason" && ($0 == 0 || tokens[$0 - 1] != ".") }
        let result = matching?.count == 1 && assignments.count == 1 && inputs.count == 1
        cache[key] = result
        return result
    }

    private struct Call {
        let node: FunctionCallExprSyntax
        let name: TokenSyntax
        let reason: LabeledExprSyntax
        let metadata: ExprSyntax?

        init?(_ node: FunctionCallExprSyntax) {
            guard let reason = node.arguments.first(where: { $0.label?.text == "reason" }),
                  let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  ["StyleViolation", "ReasonedRuleViolation", "init"].contains(name.text) else { return nil }
            self.node = node
            self.name = name
            self.reason = reason
            metadata = node.arguments.first(where: { $0.label?.text == "ruleDescription" })?.expression
        }

        func initializer(in path: URL, arguments: [String]) -> Info? {
            Self.initializer(at: name, in: path, arguments: arguments)
        }

        private static func initializer(at token: TokenSyntax, in path: URL, arguments: [String]) -> Info? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled() else { return nil }
            let secondary = info["key.secondary_symbols"] as? [Info] ?? []
            return ([info] + secondary).filter {
                guard $0["key.kind"] as? String == "source.lang.swift.ref.function.constructor",
                      $0["key.modulename"] as? String == "SwiftLintCore",
                      let usr = $0["key.usr"] as? String, let name = $0["key.name"] as? String else { return false }
                return (usr.hasPrefix("s:13SwiftLintCore14StyleViolationV") &&
                    name == "init(ruleDescription:severity:location:reason:)") ||
                    (usr.hasPrefix("s:13SwiftLintCore21ReasonedRuleViolationV") &&
                     name == "init(position:reason:severity:correction:)")
            }.onlyElement
        }

        func isDefault(
            _ description: ExprSyntax, constants: FileLocalConstants, path: URL, arguments: [String]
        ) -> Bool {
            let value = reason.expression
            if let member = value.as(MemberAccessExprSyntax.self), let base = member.base,
               member.declName.baseName.text == "description",
               base.trimmedDescription == description.trimmedDescription,
               let field = ResolvedSymbolPath(at: member.declName.baseName, in: path, compilerArguments: arguments),
               field.components == ["SwiftLintCore", "RuleDescription", "description"],
               Self.isStable(description, path: path, arguments: arguments) {
                return true
            }
            var seen = Set<Int>()
            guard let literal = constants.value(of: value, in: path, arguments: arguments, visited: &seen)?
                .as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
            seen.removeAll()
            guard let binding = constants.value(of: description, in: path, arguments: arguments, visited: &seen),
                  let creation = binding.as(FunctionCallExprSyntax.self),
                  let type = creation.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let input = creation.arguments.first(where: { $0.label?.text == "description" })?.expression,
                  Self.isStandardDescription(type, path: path, arguments: arguments),
                  let text = constants.value(of: input, in: path, arguments: arguments, visited: &seen)?
                    .as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
            return literal.utf8.elementsEqual(text.utf8)
        }

        private static func isStandardDescription(_ token: TokenSyntax, path: URL, arguments: [String]) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(),
                  info["key.usr"] as? String == "s:13SwiftLintCore15RuleDescriptionV",
                  let secondary = info["key.secondary_symbols"] as? [Info],
                  let initializer = secondary.filter({ $0["key.kind"] as? String ==
                      "source.lang.swift.ref.function.constructor"
                  }).onlyElement else { return false }
            let prefix = "init(identifier:name:description:rationale:kind:"
            return initializer["key.modulename"] as? String == "SwiftLintCore" &&
                (initializer["key.name"] as? String)?.hasPrefix(prefix) == true
        }

        private static func isStable(_ expression: ExprSyntax, path: URL, arguments: [String]) -> Bool {
            let token: TokenSyntax
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                token = reference.baseName
                if ["Self", "self"].contains(token.text) {
                    return true
                }
            } else if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base,
                      isStable(base, path: path, arguments: arguments) {
                token = member.declName.baseName
            } else {
                return false
            }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), let kind = info["key.kind"] as? String
            else { return false }
            if ["struct", "class", "enum"].contains(where: { kind == "source.lang.swift.ref." + $0 }) {
                return true
            }
            let declaration = info["key.annotated_decl"] as? String ?? ""
            return declaration.hasPrefix("<Declaration>let ") || declaration.hasPrefix("<Declaration>static let ")
        }

        func retainsInitializer(_ identity: String, in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            guard let index = node.arguments.firstIndex(of: reason) else { return false }
            let previous = node.arguments[..<index].last?.trailingComma
            let from = previous?.positionAfterSkippingLeadingTrivia ?? reason.positionAfterSkippingLeadingTrivia
            let end = reason.expression.endPositionBeforeTrailingTrivia
            var bytes = Array(file.contents.utf8)
            bytes.removeSubrange(from.utf8Offset..<end.utf8Offset)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                Self.initializer(at: name, in: virtual, arguments: inputs)?["key.usr"] as? String == identity
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [Call]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let call = Call(node) {
                calls.append(call)
            }
        }
    }
}
