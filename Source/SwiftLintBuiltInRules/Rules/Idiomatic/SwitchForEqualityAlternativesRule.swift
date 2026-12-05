import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SwitchForEqualityAlternativesRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "switch_for_equality_alternatives",
        name: "Switch for Equality Alternatives",
        description: "Use a switch case for three or more literal alternatives on one immutable value",
        rationale: """
            A single case with several patterns describes alternatives without repeating the subject or
            constructing a collection. The analyzer checks Swift integer and string comparisons, boolean
            disjunction and the matching operator for each proposed literal pattern. Two comparisons and
            conditions with side effects can be clearer in their original form.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: Int) { if x == 1 || x == 2 { print(x) } }",
            "func f(_ x: Int, _ y: Int) { if x == 1 || x == 2 || y == 3 { print(x) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ x: Int) { ↓if x == 1 || 2 == x || x == 3 { print(x) } }",
            #"func f(_ x: String) { ↓if x == "a" || x == "b" || x == "c" { print(x) } }"#,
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
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let first = candidate.alternatives.first, let type = types[first.subject],
                  Self.scalarTypes.contains(type), first.subject.baseName.refersToImmutableLocalValue(
                      in: file, path: path, compilerArguments: compilerArguments
                  ), candidate.isStandard(type: type, types: types, path: path, arguments: compilerArguments),
                  candidate.verifiesPatternMatching(
                      type: type, contents: bytes, path: path, arguments: compilerArguments
                  )
            else { return nil }
            let location = Location(file: file, position: candidate.node.ifKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let scalarTypes = Set(["Swift.String"] + ["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}

private extension SwitchForEqualityAlternativesRule {
    enum Literal: Hashable {
        case integer(Int64)
        case string(String)
    }

    struct Alternative {
        let subject: DeclReferenceExprSyntax
        let literal: ExprSyntax
        let value: Literal
        let comparison: TokenSyntax

        init?(_ node: InfixOperatorExprSyntax, comparison: TokenSyntax) {
            guard comparison.text == "==" else { return nil }
            if let ref = node.leftOperand.as(DeclReferenceExprSyntax.self) {
                (subject, literal) = (ref, node.rightOperand)
            } else if let ref = node.rightOperand.as(DeclReferenceExprSyntax.self) {
                (subject, literal) = (ref, node.leftOperand)
            } else {
                return nil
            }
            if let number = literal.signedIntegerLiteralValue {
                value = .integer(number)
            } else if let text = literal.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                value = .string(text)
            } else {
                return nil
            }
            self.comparison = comparison
        }
    }

    struct Candidate {
        let node: IfExprSyntax
        let condition: ExprSyntax
        let alternatives: [Alternative]
        let disjunctions: [TokenSyntax]

        init?(_ node: IfExprSyntax) {
            guard node.elseBody?.is(IfExprSyntax.self) != true,
                  let condition = node.conditions.onlyElement?.condition.as(ExprSyntax.self),
                  condition.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            var stack = [condition]
            var tests = [Alternative]()
            var operators = [TokenSyntax]()
            while let next = stack.popLast() {
                guard let expr = next.as(InfixOperatorExprSyntax.self),
                      let operation = expr.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return nil }
                if operation.text == "||" {
                    operators.append(operation)
                    stack.append(expr.rightOperand)
                    stack.append(expr.leftOperand)
                } else if let test = Alternative(expr, comparison: operation) {
                    tests.append(test)
                } else {
                    return nil
                }
            }
            guard tests.count >= 3, Set(tests.map(\.value)).count == tests.count,
                  !node.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.tokenKind == .keyword(.break) || $0.tokenKind == .keyword(.fallthrough)
                  }) else { return nil }
            self.node = node
            self.condition = condition
            alternatives = tests
            disjunctions = operators
        }

        func isStandard(type: String, types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            guard let first = alternatives.first, let usr = Self.usr(first.subject.baseName, path, arguments),
                  disjunctions.allSatisfy({
                      $0.refersToStandardLibrarySymbol(named: "||(_:_:)", in: path, compilerArguments: arguments)
                  }) else { return false }
            return alternatives.allSatisfy { alternative in
                if let prefix = alternative.literal.as(PrefixOperatorExprSyntax.self), types[prefix.expression] != nil {
                    return false
                }
                return types[alternative.subject] == type && types[alternative.literal] == type &&
                    Self.usr(alternative.subject.baseName, path, arguments) == usr &&
                    alternative.comparison.refersToStandardLibrarySymbol(named: "==(_:_:)", in: path,
                                                                         compilerArguments: arguments)
            }
        }

        func verifiesPatternMatching(type: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = condition.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<condition.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            var replacement = ""
            var operators = [Int]()
            var literals = [Range<Int>]()
            for alternative in alternatives {
                if !replacement.isEmpty {
                    replacement += " || "
                }
                let literalStart = start + replacement.utf8.count
                replacement += alternative.literal.trimmedDescription
                literals.append(literalStart..<(start + replacement.utf8.count))
                replacement += " "
                operators.append(start + replacement.utf8.count)
                replacement += "~= " + alternative.subject.trimmedDescription
            }
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: source)
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard types[start..<(start + replacement.utf8.count)] == "Swift.Bool",
                      literals.allSatisfy({ types[$0] == type }) else { return false }
                return operators.allSatisfy { offset in
                    tree.token(at: AbsolutePosition(utf8Offset: offset))?.refersToStandardLibrarySymbol(
                        named: "~=(_:_:)", in: file, compilerArguments: args
                    ) == true
                }
            }
        }

        private static func usr(_ token: TokenSyntax, _ path: URL, _ arguments: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? request.sendIfNotDisabled())?["key.usr"] as? String
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: IfExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
