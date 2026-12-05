import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SwitchForTypeChecksRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "switch_for_type_checks",
        name: "Switch for Type Checks",
        description: "Consider a switch when an if tests the same stable value against several types",
        rationale: """
            A switch can present the same alternatives as ordered type patterns. Keep the written types,
            their order and the original branch bodies. A common protocol is suitable only when it accepts
            exactly the intended values. The analyzer checks an immutable local or ordinary parameter of
            type Any or AnyObject, resolves each target type, and gives a review suggestion without editing.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: Any, _ y: Any) { if x is Int || y is String { print(x) } }",
            "func f(_ x: () -> Any) { if x() is Int || x() is String { print(1) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ x: Any) { ↓if x is Int || x is String { print(x) } }",
            "func f(_ x: Any) { ↓if x is Int { print(1) } else if x is String { print(2) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(file: file, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.keyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension SwitchForTypeChecksRule {
    struct Test {
        let subject: TokenSyntax
        let typeName: TokenSyntax

        init?(_ test: IsExprSyntax) {
            guard let reference = test.expression.as(DeclReferenceExprSyntax.self) else { return nil }
            if let type = test.type.as(IdentifierTypeSyntax.self), type.genericArgumentClause == nil {
                typeName = type.name
            } else if let type = test.type.as(MemberTypeSyntax.self), type.genericArgumentClause == nil,
                      let base = type.baseType.as(IdentifierTypeSyntax.self), base.genericArgumentClause == nil {
                typeName = type.name
            } else {
                return nil
            }
            subject = reference.baseName
        }
    }

    struct Candidate {
        let keyword: TokenSyntax
        private var tests = [Test]()
        private var disjunctions = [TokenSyntax]()

        init?(_ node: IfExprSyntax) {
            keyword = node.ifKeyword
            guard node.parent?.is(IfExprSyntax.self) != true else { return nil }
            var clause: IfExprSyntax? = node
            while let branch = clause {
                guard let condition = branch.conditions.onlyElement?.condition.as(ExprSyntax.self),
                      collect(condition) else { return nil }
                clause = branch.elseBody?.as(IfExprSyntax.self)
            }
            guard tests.count > 1, Self.isOrdinaryStatement(node),
                  !node.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.tokenKind == .keyword(.break) || $0.tokenKind == .keyword(.fallthrough)
                  }) else { return nil }
        }

        private mutating func collect(_ condition: ExprSyntax) -> Bool {
            if let check = condition.as(IsExprSyntax.self), let test = Test(check) {
                tests.append(test)
                return true
            }
            if let tuple = condition.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
               element.label == nil {
                return collect(element.expression)
            }
            guard let binary = condition.as(InfixOperatorExprSyntax.self),
                  let operation = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  operation.text == "||" else { return false }
            disjunctions.append(operation)
            return collect(binary.leftOperand) && collect(binary.rightOperand)
        }

        func matches(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            guard let first = tests.first?.subject,
                  first.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
                  let subject = symbol(first, path, arguments), let usr = subject.symbolIdentifier,
                  ["$sypD", "$syXlD"].contains(subject.value["key.typeusr"] as? String),
                  disjunctions.allSatisfy({
                      $0.refersToStandardLibrarySymbol(named: "||(_:_:)", in: path, compilerArguments: arguments)
                  }) else { return false }
            var types = Set<String>()
            for test in tests {
                guard symbol(test.subject, path, arguments)?.symbolIdentifier == usr,
                      let type = symbol(test.typeName, path, arguments)?.value["key.typeusr"] as? String,
                      !["$sypmD", "$syXlmD"].contains(type), types.insert(type).inserted else { return false }
            }
            return true
        }

        private func symbol(_ token: TokenSyntax, _ path: URL, _ args: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        private static func isOrdinaryStatement(_ node: IfExprSyntax) -> Bool {
            guard node.parent?.is(CodeBlockItemSyntax.self) == true ||
                node.parent?.as(ExpressionStmtSyntax.self)?.parent?.is(CodeBlockItemSyntax.self) == true
            else { return false }
            var ancestor = node.parent
            while let parent = ancestor {
                if parent.is(ClosureExprSyntax.self) {
                    return false
                }
                if let function = parent.as(FunctionDeclSyntax.self) {
                    return function.attributes.isEmpty
                }
                if parent.isProtocol((any DeclGroupSyntax).self) {
                    return false
                }
                ancestor = parent.parent
            }
            return true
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
