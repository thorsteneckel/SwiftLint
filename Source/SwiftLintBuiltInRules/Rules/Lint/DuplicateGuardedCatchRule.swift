import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DuplicateGuardedCatchRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_guarded_catch",
        name: "Duplicate Guarded Catch",
        description: "An earlier handler already matches this enum case and integer payload",
        rationale: """
            Matching the same case of a concrete thrown enum against the same integer twice makes the later
            alternative unreachable. A literal pattern and an equality guard can express the same condition.
            Check the selected enum case, payload binding and comparison symbols before diagnosing a duplicate.
            Distinct payloads, other guard expressions and custom pattern matching can select different handlers.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            enum E: Error { case code(Int) }
            func f(_ n: Int) throws {
                do { throw E.code(n) } catch E.code(1) {} catch E.code(2) {}
            }
            """,
            """
            enum E: Error { case code(Int) }
            func f(_ n: Int) throws {
                do { throw E.code(n) } catch let E.code(x) where x > 0 {} catch E.code(0) {}
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            enum E: Error { case code(Int) }
            func f(_ n: Int) throws {
                do { throw E.code(n) } catch E.code(1) {} catch E.↓code(1) {}
            }
            """,
            """
            enum E: Error { case code(Int) }
            func f(_ n: Int) throws {
                do { throw E.code(n) }
                catch let E.code(x) where x == 4 {}
                catch E.↓code(let other) where 4 == other {}
            }
            """,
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
        guard visitor.groups.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let patterns = file.standardPatternMatches(path: path, arguments: compilerArguments)
        return visitor.groups.flatMap { group -> [StyleViolation] in
            var seen = Set<CatchSignature>()
            return group.items.compactMap { item in
                guard let signature = item.signature(types: types, patterns: patterns, path: path,
                                                     arguments: compilerArguments, block: group.block),
                      !seen.insert(signature).inserted else { return nil }
                let location = Location(file: file, position: item.element.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var groups = [(block: DoStmtSyntax, items: [CatchAlternative])]()

        override func visitPost(_ node: DoStmtSyntax) {
            let items = node.catchClauses.flatMap { $0.catchItems.compactMap(CatchAlternative.init) }
            if items.count > 1 {
                groups.append((node, items))
            }
        }
    }
}

private struct CatchSignature: Hashable {
    let element: String
    let type: String
    let value: String
    let owner: String
}

private struct CatchAlternative {
    let element: TokenSyntax
    let ownerSpelling: String?
    let literal: IntegerLiteralExprSyntax
    let comparison: TokenSyntax?
    let reference: DeclReferenceExprSyntax?
    let binding: TokenSyntax?

    init?(_ item: CatchItemSyntax) {
        guard let pattern = item.pattern,
              let call = (pattern.as(ValueBindingPatternSyntax.self)?.pattern ?? pattern)
                  .as(ExpressionPatternSyntax.self)?.expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let argument = call.arguments.onlyElement?.expression else { return nil }
        ownerSpelling = member.base?.trimmedDescription
        element = member.declName.baseName
        if let integer = argument.as(IntegerLiteralExprSyntax.self), item.whereClause == nil {
            literal = integer
            comparison = nil
            reference = nil
            binding = nil
        } else {
            guard let bound = argument.as(PatternExprSyntax.self)?.pattern,
                  let name = (bound.as(ValueBindingPatternSyntax.self)?.pattern ?? bound)
                      .as(IdentifierPatternSyntax.self)?.identifier,
                  let condition = item.whereClause?.condition.as(InfixOperatorExprSyntax.self),
                  let operation = condition.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  operation.text == "==",
                  let identifier = condition.leftOperand.as(DeclReferenceExprSyntax.self) ??
                    condition.rightOperand.as(DeclReferenceExprSyntax.self),
                  let integer = condition.leftOperand.as(IntegerLiteralExprSyntax.self) ??
                    condition.rightOperand.as(IntegerLiteralExprSyntax.self) else { return nil }
            literal = integer
            comparison = operation
            reference = identifier
            binding = name
        }
    }

    func signature(
        types: SourceKitExpressionTypes, patterns: Set<ByteCount>, path: URL, arguments: [String], block: DoStmtSyntax
    ) -> CatchSignature? {
        guard let type = types[literal], Self.integerTypes.contains(type),
              let info = element.cursor(path: path, arguments: arguments),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.enumelement") == true,
              let usr = info["key.usr"] as? String, let module = info["key.modulename"] as? String,
              let signature = info["key.typename"] as? String, signature.hasPrefix("("),
              let end = signature.range(of: ".Type) -> ")?.lowerBound else { return nil }
        let owner = String(signature[signature.index(after: signature.startIndex)..<end])
        guard block.throwsEnum(owner, qualified: module + "." + owner, spelling: ownerSpelling, types: types)
        else { return nil }
        if let comparison, let reference, let binding {
            guard types[reference] == type,
                  comparison.refersToStandardLibrarySymbol(named: "==(_:_:)", in: path, compilerArguments: arguments),
                  let local = reference.baseName.cursor(path: path, arguments: arguments),
                  local["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
                  (local["key.offset"] as? Int64) == Int64(binding.positionAfterSkippingLeadingTrivia.utf8Offset)
            else { return nil }
        } else if !patterns.contains(ByteCount(literal.positionAfterSkippingLeadingTrivia.utf8Offset)) {
            return nil
        }
        return CatchSignature(element: usr, type: type, value: literal.patternValue, owner: owner)
    }

    private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}

private extension IntegerLiteralExprSyntax {
    var patternValue: String {
        let spelling = literal.text.replacingOccurrences(of: "_", with: "").lowercased()
        let radix: Int
        switch spelling.prefix(2) {
        case "0x": radix = 16
        case "0o": radix = 8
        case "0b": radix = 2
        default: radix = 10
        }
        let digits = spelling.dropFirst(radix == 10 ? 0 : 2).drop { $0 == "0" }
        if digits.isEmpty {
            return "0"
        }
        if let value = UInt64(digits, radix: radix) {
            return String(value)
        }
        return "\(radix)#\(digits)"
    }
}

private extension DoStmtSyntax {
    func throwsEnum(_ owner: String, qualified: String, spelling: String?, types: SourceKitExpressionTypes) -> Bool {
        if let declared = throwsClause?.type?.as(IdentifierTypeSyntax.self) {
            return declared.genericArgumentClause == nil && declared.name.text == owner &&
                (spelling == nil || spelling == owner)
        }
        guard let statement = body.statements.onlyElement else { return false }
        if let value = statement.item.as(ThrowStmtSyntax.self)?.expression {
            return types[value] == qualified && !value.tokens(viewMode: .sourceAccurate).contains {
                $0.tokenKind == .keyword(.try) || $0.tokenKind == .pound
            }
        }
        guard let attempt = statement.item.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil, let function = types[call.calledExpression] else { return false }
        return function.hasPrefix("() throws(\(qualified)) -> ")
    }
}

private extension SwiftLintFile {
    func standardPatternMatches(path: URL, arguments: [String]) -> Set<ByteCount> {
        guard let index = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
        else { return [] }
        return Set(SourceKittenDictionary(index).traverseEntitiesDepthFirst { _, entity -> ByteCount? in
            // The implicit reference is Swift's generic Equatable pattern-matching operator.
            guard entity.kind == "source.lang.swift.ref.function.operator.infix",
                  entity.value["key.usr"]?.isEqualTo("s:s2teoiySbx_xtSQRzlF") == true,
                  entity.value["key.is_implicit"]?.isEqualTo(true) == true, let line = entity.line,
                  let column = entity.column else { return nil }
            return stringView.byteOffset(forLine: line, bytePosition: column)
        })
    }
}

private extension TokenSyntax {
    func cursor(path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        return try? Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
            .sendIfNotDisabled()
    }
}
