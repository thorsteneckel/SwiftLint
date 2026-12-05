import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PredicateMethodNameRule: AnalyzerRule {
    var configuration = PredicateMethodNameConfiguration()

    static let description = RuleDescription(
        identifier: "predicate_method_name",
        name: "Predicate Method Name",
        description: "Use a Boolean method name that reads as a statement with its argument labels",
        rationale: """
            A query such as canRetry(for:) reads naturally at the call site. A name already beginning
            with getIs or getCan can drop the extra verb if its body is a single predicate expression.
            Other names are checked only when method_names configures a preferred base name for
            Type.method(labels:) or Module.Type.method(labels:). Argument labels stay attached to the
            proposed name. Public API receives a compatibility review hint. Protocol requirements,
            action methods, Objective-C selectors and conflicting declarations are exempt.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "struct Store { func contains(_ value: Int) -> Bool { value > 0 } }",
            "struct Store { func getIsReady() -> Bool { print(\"refresh\"); return true } }",
        ]),
        triggeringExamples: #examples([
            "struct Store { func ↓getCanRetry(for attempts: Int) -> Bool { attempts < 3 } }",
            "struct Store { func ↓getIsReady() -> Bool { 1 == 1 } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let candidates = visitor.methods.compactMap { method in
            Candidate(method, names: configuration.methodNames.names, path: path, arguments: compilerArguments)
        }
        guard candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let witnesses = Self.externalWitnesses(file: file, path: path, arguments: compilerArguments)
        else { return [] }
        let bytes = Array(file.contents.utf8)
        return candidates.compactMap { candidate in
            guard !witnesses.contains(candidate.usr),
                  candidate.canDeclarePreferredName(bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.function.name.positionAfterSkippingLeadingTrivia
            let original = candidate.original
            let preferred = candidate.preferredCall
            let reason = candidate.isPublic
                ? "Review the public predicate `\(original)` for a compatible migration to `\(preferred)`"
                : "Name the predicate `\(preferred)` so its call reads as a statement"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }

    private static func externalWitnesses(file: SwiftLintFile, path: URL, arguments: [String]) -> Set<String>? {
        guard !arguments.contains("-filelist"), !arguments.contains(where: { $0.hasPrefix("@") }) else { return nil }
        var witnesses = Set<String>()
        for input in Set(arguments.filter { $0.hasSuffix(".swift") }).union([path.filepath]) {
            let url = URL(fileURLWithPath: input)
            guard let source = input == path.filepath ? file : SwiftLintFile(path: url) else { return nil }
            if source.contents.contains("extension") {
                guard let found = url.methodWitnessUSRs(compilerArguments: arguments) else { return nil }
                witnesses.formUnion(found)
            }
        }
        return witnesses
    }
}

private extension PredicateMethodNameRule {
    final class Visitor: SyntaxVisitor {
        var methods = [FunctionDeclSyntax]()

        override func visitPost(_ node: FunctionDeclSyntax) { methods.append(node) }
    }

    struct Candidate {
        let function: FunctionDeclSyntax
        let usr: String
        let original: String
        let preferred: String
        let preferredCall: String
        let isPublic: Bool

        init?(_ function: FunctionDeclSyntax, names: [String: String], path: URL, arguments: [String]) {
            let validModifiers = ["internal", "private", "fileprivate", "public", "final"]
            guard function.attributes.isEmpty, function.genericParameterClause == nil,
                  function.genericWhereClause == nil,
                  function.signature.effectSpecifiers == nil,
                  function.modifiers.allSatisfy({ validModifiers.contains($0.name.text) }),
                  let body = function.body?.statements.onlyElement,
                  let expression = body.item.as(ReturnStmtSyntax.self)?.expression ?? body.item.as(ExprSyntax.self),
                  Self.isQuery(expression), let result = function.signature.returnClause?.type,
                  let token = result.as(IdentifierTypeSyntax.self)?.name ?? result.as(MemberTypeSyntax.self)?.name,
                  let block = function.parent?.parent?.parent?.as(MemberBlockSyntax.self),
                  let owner = Self.owner(of: block) else { return nil }
            let name = function.name.text
            let parameters = function.signature.parameterClause.parameters
            let labels = "(" + parameters.map { $0.firstName.text + ":" }.joined() + ")"
            let key = owner + "." + name + labels
            let fallback = Self.defaultName(name, expression: expression, parameters: parameters)
            guard fallback != nil || names.keys.contains(where: { $0 == key || $0.hasSuffix("." + key) }),
                  token.predicateSymbol(path: path, arguments: arguments)?.value["key.typeusr"] as? String == "$sSbmD",
                  let symbol = function.name.predicateSymbol(path: path, arguments: arguments),
                  symbol.kind == "source.lang.swift.decl.function.method.instance",
                  symbol.value["key.overrides"] == nil,
                  let usr = symbol.symbolIdentifier, let module = symbol.moduleName,
                  let preferred = names[module + "." + key] ?? names[key] ?? fallback,
                  !preferred.utf8.elementsEqual(name.utf8) else { return nil }
            self.function = function
            self.usr = usr
            self.original = name + labels
            self.preferred = preferred
            self.preferredCall = preferred + labels
            isPublic = function.modifiers.contains { $0.name.tokenKind == .keyword(.public) }
        }

        func canDeclarePreferredName(bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            guard let body = function.body else { return false }
            let insert = function.endPositionBeforeTrailingTrivia.utf8Offset
            let prefix = function.positionAfterSkippingLeadingTrivia.utf8Offset
            let name = function.name.positionAfterSkippingLeadingTrivia.utf8Offset
            let suffix = function.name.endPositionBeforeTrailingTrivia.utf8Offset
            let end = body.leftBrace.positionAfterSkippingLeadingTrivia.utf8Offset
            guard prefix <= name, suffix <= end, end <= insert, insert <= bytes.count else { return false }
            let header = Array(bytes[prefix..<name]) + preferred.utf8 + bytes[suffix..<end]
            var revised = bytes
            revised.insert(contentsOf: [10] + header + "{ Swift.fatalError() }\n".utf8, at: insert)
            guard let text = String(bytes: revised, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: text, compilerArguments: arguments) { _, _ in true }
        }

        private static func owner(of block: MemberBlockSyntax) -> String? {
            guard block.parent?.parent?.parent?.parent?.is(SourceFileSyntax.self) == true else { return nil }
            if let value = block.parent?.as(StructDeclSyntax.self), value.attributes.isEmpty {
                return value.name.text
            }
            guard let type = block.parent?.as(ClassDeclSyntax.self), type.attributes.isEmpty,
                  type.inheritanceClause == nil,
                  type.modifiers.contains(where: { $0.name.tokenKind == .keyword(.final) }) else { return nil }
            return type.name.text
        }

        private static func isQuery(_ expression: ExprSyntax) -> Bool {
            if let infix = expression.as(InfixOperatorExprSyntax.self) {
                guard let operation = infix.operator.as(BinaryOperatorExprSyntax.self),
                      ["==", "!=", "<", ">", "<=", ">=", "&&", "||"].contains(operation.operator.text)
                else { return false }
                return isQuery(infix.leftOperand) && isQuery(infix.rightOperand)
            }
            if let prefix = expression.as(PrefixOperatorExprSyntax.self) {
                return prefix.operator.text == "!" && isQuery(prefix.expression)
            }
            if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base {
                return isQuery(base)
            }
            return expression.is(DeclReferenceExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) ||
                expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
                expression.is(NilLiteralExprSyntax.self)
        }

        private static func defaultName(
            _ name: String, expression: ExprSyntax, parameters: FunctionParameterListSyntax
        ) -> String? {
            guard name.hasPrefix("get") else { return nil }
            let rest = name.dropFirst(3)
            guard let word = ["Is", "Has", "Can", "Should"].first(where: {
                rest.hasPrefix($0) && rest.dropFirst($0.count).first?.isUppercase == true
            }), expression.is(InfixOperatorExprSyntax.self) || expression.is(PrefixOperatorExprSyntax.self) ||
                expression.is(BooleanLiteralExprSyntax.self) ||
                (parameters.isNotEmpty && expression.is(DeclReferenceExprSyntax.self)) else { return nil }
            return word.lowercased() + rest.dropFirst(word.count)
        }
    }
}

private extension TokenSyntax {
    func predicateSymbol(path: URL, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
