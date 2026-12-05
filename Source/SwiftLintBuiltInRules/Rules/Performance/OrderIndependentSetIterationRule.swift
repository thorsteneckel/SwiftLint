import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct OrderIndependentSetIterationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "order_independent_set_iteration",
        name: "Order Independent Set Iteration",
        description: "Iterate over distinct literals directly when the loop produces the same result in every order",
        rationale: """
            Distinct integer literals need no hash table to eliminate duplicates. A plain local integer
            updated only by bitwise OR, AND, XOR, wrapping sum or wrapping product has the same result
            in any order. Keep the integer element type when replacing the set with its array literal.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func f() { for n in Set([1, 2]) { print(n) } }",
            "func f() { var x = 0; for n in Set([1, 1]) { x |= n }; print(x) }",
        ]),
        triggeringExamples: #examples([
            "func f() { var x = 0; for n in ↓Set([1, 2]) { x |= n }; print(x) }",
            "func f() { var x: UInt8 = 0; for n in ↓Set<UInt8>([1, 2]) { x &+= n }; print(x) }",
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
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let type = types[candidate.update.element], Self.integers.contains(type),
                  types[candidate.update.target] == type, types[candidate.loop.sequence] == "Swift.Set<\(type)>",
                  candidate.array.elements.allSatisfy({ types[$0.expression] == type }),
                  let target = candidate.targetIdentity(file: file, path: path, args: compilerArguments),
                  candidate.isStandard(path: path, arguments: compilerArguments),
                  candidate.verifies(
                      arrayOf: type, target: target, contents: bytes, path: path, args: compilerArguments
                  )
            else { return nil }
            let location = Location(file: file, position: candidate.loop.sequence.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let integers = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}

private extension OrderIndependentSetIterationRule {
    struct Update {
        let target: DeclReferenceExprSyntax
        let element: DeclReferenceExprSyntax
        let operation: TokenSyntax

        init?(_ loop: ForStmtSyntax) {
            guard let expression = loop.body.statements.onlyElement?.item.as(SequenceExprSyntax.self),
                  expression.elements.count == 3,
                  let first = expression.elements.first?.as(DeclReferenceExprSyntax.self),
                  let last = expression.elements.last?.as(DeclReferenceExprSyntax.self),
                  let token = expression.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["|=", "&=", "^=", "&+=", "&*="].contains(token.text) else { return nil }
            (target, element, operation) = (first, last, token)
        }
    }

    struct Candidate {
        let loop: ForStmtSyntax
        let name: TokenSyntax
        let binding: TokenSyntax
        let array: ArrayExprSyntax
        let update: Update

        init?(_ loop: ForStmtSyntax) {
            guard !loop.hasError, loop.whereClause == nil, loop.caseKeyword == nil, loop.awaitKeyword == nil,
                  let binding = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let call = loop.sequence.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, argument.label == nil,
                  let array = argument.expression.as(ArrayExprSyntax.self), array.elements.count >= 2,
                  let name = Self.setName(call.calledExpression), let update = Update(loop),
                  call.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            let numbers = array.elements.compactMap(\.expression.signedIntegerLiteralValue)
            guard Set(numbers).count == array.elements.count else { return nil }
            self.loop = loop
            self.binding = binding
            self.name = name
            self.array = array
            self.update = update
        }

        private static func setName(_ expr: ExprSyntax) -> TokenSyntax? {
            let nominal = expr.as(GenericSpecializationExprSyntax.self)?.expression ?? expr
            if let direct = nominal.as(DeclReferenceExprSyntax.self), direct.baseName.text == "Set" {
                return direct.baseName
            }
            guard let member = nominal.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "Set",
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
            return member.declName.baseName
        }

        private func symbol(_ token: TokenSyntax, in path: URL, args: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        func isStandard(path: URL, arguments: [String]) -> Bool {
            guard let type = symbol(name, in: path, args: arguments), type.symbolIdentifier == "s:Sh",
                  type.secondarySymbols.contains(where: {
                      $0.symbolIdentifier == "s:ShyShyxGqd__nc7ElementQyd__RszSTRd__lufc"
                  }),
                  let loopVariable = symbol(binding, in: path, args: arguments)?.symbolIdentifier,
                  symbol(update.element.baseName, in: path, args: arguments)?.symbolIdentifier == loopVariable else {
                return false
            }
            return update.operation.refersToStandardLibrarySymbol(
                named: update.operation.text + "(_:_:)", in: path, compilerArguments: arguments
            )
        }

        func targetIdentity(file: SwiftLintFile, path: URL, args: [String]) -> String? {
            guard let info = symbol(update.target.baseName, in: path, args: args),
                  info.kind == "source.lang.swift.ref.var.local",
                  path.matchesSourceKitFilePath(info.value["key.filepath"] as? String),
                  let offset = info.value["key.offset"] as? Int64,
                  let declared = file.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset))),
                  let pattern = declared.parent?.as(IdentifierPatternSyntax.self),
                  let binding = pattern.parent?.as(PatternBindingSyntax.self),
                  binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.tokenKind == .keyword(.var), variable.attributes.isEmpty,
                  variable.modifiers.isEmpty else { return nil }
            return info.symbolIdentifier
        }

        func verifies(arrayOf type: String, target: String, contents: [UInt8], path: URL, args: [String]) -> Bool {
            let start = loop.sequence.positionAfterSkippingLeadingTrivia.utf8Offset
            let extent = start..<loop.sequence.endPositionBeforeTrailingTrivia.utf8Offset
            guard extent.upperBound <= contents.count else { return false }
            let direct = array.trimmedDescription + (type == "Swift.Int" ? "" : " as [\(type)]")
            var bytes = contents
            bytes.replaceSubrange(extent, with: direct.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8),
                  let next = Parser.parse(source: source).token(at: loop.forKeyword.positionAfterSkippingLeadingTrivia)?
                    .parent?.as(ForStmtSyntax.self), let fresh = Update(next),
                  let binding = next.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard types[next.sequence] == "Swift.Array<\(type)>", types[fresh.element] == type,
                      types[fresh.target] == type,
                      let item = symbol(binding, in: file, args: args)?.symbolIdentifier,
                      symbol(fresh.element.baseName, in: file, args: args)?.symbolIdentifier == item,
                      symbol(fresh.target.baseName, in: file, args: args)?.symbolIdentifier == target else {
                    return false
                }
                return fresh.operation.refersToStandardLibrarySymbol(
                    named: update.operation.text + "(_:_:)", in: file, compilerArguments: args
                )
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: ForStmtSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
