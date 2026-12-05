import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ReuseIterationElementRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "reuse_iteration_element",
        name: "Reuse Iteration Element",
        description: "Use the element from the loop pattern when reading the same immutable array or dictionary",
        rationale: """
            A standard array starts at index zero, so its enumerated offset identifies the element in that iteration.
            A dictionary pair already contains its value, including a stored nil. The analyzer checks direct local
            initializers and returns inside the loop, verifies the original collection and key declarations, and
            resolves the proposed binding with the original result type. It handles standard scalars and optional
            scalars, which excludes custom bridging. A slice can have a nonzero start index.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: ArraySlice<Int>) { for (i, _) in a.enumerated() { let x = a[i]; print(x) } }",
            "func f(_ d: [String: Int]) { for (k, _) in d { let x = d[k]; print(x as Any) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) { for (i, _) in a.enumerated() { let x = ↓a[i]; print(x) } }",
            "func f(_ d: [String: Int?]) { for (k, v) in d { let x = ↓d[k]!; print(x as Any, v as Any) } }",
        ]),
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
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { read in
            guard let reason = read.recommendation(file: file, path: path, arguments: compilerArguments,
                                                   types: types, bytes: bytes) else { return nil }
            let location = Location(file: file, position: read.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension ReuseIterationElementRule {
    struct Loop {
        let collection: DeclReferenceExprSyntax
        let enumerated: TokenSyntax?
        let key: TokenSyntax
        let value: TokenSyntax
        let name: String

        init?(_ node: ForStmtSyntax) {
            guard node.tryKeyword == nil, node.awaitKeyword == nil, node.caseKeyword == nil,
                  node.typeAnnotation == nil, let pattern = node.pattern.as(TuplePatternSyntax.self),
                  pattern.elements.count == 2, pattern.elements.allSatisfy({ $0.label == nil }),
                  let key = pattern.elements.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let second = pattern.elements.last?.pattern,
                  let value = second.as(IdentifierPatternSyntax.self)?.identifier ??
                      second.as(WildcardPatternSyntax.self)?.wildcard else { return nil }
            self.key = key
            self.value = value
            name = value.tokenKind == .wildcard ? "iterationElement" : value.text
            if value.tokenKind == .wildcard {
                let proposed = name
                guard !node.tokens(viewMode: .sourceAccurate).contains(where: {
                    $0.text == proposed || $0.text == "`\(proposed)`"
                }) else { return nil }
            }
            if let reference = node.sequence.as(DeclReferenceExprSyntax.self) {
                collection = reference
                enumerated = nil
            } else {
                guard let call = node.sequence.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                      call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "enumerated",
                      let reference = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
                collection = reference
                enumerated = member.declName.baseName
            }
        }
    }

    struct Read {
        let loop: Loop
        let expression: ExprSyntax
        let access: SubscriptCallExprSyntax
        let base: DeclReferenceExprSyntax
        let key: DeclReferenceExprSyntax

        init?(_ expression: ExprSyntax, loop: Loop) {
            let lookup = loop.enumerated == nil ? expression.as(ForceUnwrapExprSyntax.self)?.expression : expression
            guard let access = lookup?.as(SubscriptCallExprSyntax.self),
                  let base = access.calledExpression.as(DeclReferenceExprSyntax.self),
                  let argument = access.arguments.onlyElement, argument.label == nil,
                  let key = argument.expression.as(DeclReferenceExprSyntax.self) else { return nil }
            self.loop = loop
            self.expression = expression
            self.access = access
            self.base = base
            self.key = key
        }

        func recommendation(
            file: SwiftLintFile, path: URL, arguments: [String], types: SourceKitExpressionTypes, bytes: [UInt8]
        ) -> String? {
            let expectedKey = loop.key.positionAfterSkippingLeadingTrivia
            let reference = loop.collection.baseName
            guard let elementType = types[expression], Self.isScalarElement(elementType),
                  let collectionType = types[loop.collection],
                  reference.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
                  let declaration = reference.localDeclaration(in: path, arguments: arguments),
                  base.baseName.localDeclaration(in: path, arguments: arguments) == declaration,
                  key.baseName.localDeclaration(in: path, arguments: arguments) == expectedKey,
                  access.leftSquare.refersToStandardLibrarySymbol(named: "subscript(_:)", in: path,
                                                                  compilerArguments: arguments) else { return nil }
            if let enumerated = loop.enumerated {
                guard collectionType == "Swift.Array<\(elementType)>",
                      enumerated.refersToStandardLibrarySymbol(
                          named: "enumerated()", in: path, compilerArguments: arguments
                      ) else { return nil }
            } else {
                // Floating-point NaN can be yielded as a key and still fail a lookup in the same dictionary.
                guard let type = types[key], ["Swift.Int", "Swift.UInt", "Swift.String", "Swift.Bool"].contains(type),
                      collectionType == "Swift.Dictionary<\(type), \(elementType)>" else { return nil }
            }
            guard let name = verifiedName(elementType, bytes: bytes, path: path, arguments: arguments)
            else { return nil }
            return loop.value.tokenKind == .wildcard ? "Bind the loop's value as `\(name)` and reuse it" :
                "Reuse the loop's value `\(name)`"
        }

        private static func isScalarElement(_ type: String) -> Bool {
            var value = type[...]
            while value.hasPrefix("Swift.Optional<"), value.hasSuffix(">") {
                value = value.dropFirst("Swift.Optional<".count).dropLast()
            }
            return StandardScalarTypes.names.contains(String(value))
        }

        private func verifiedName(_ type: String, bytes: [UInt8], path: URL, arguments: [String]) -> String? {
            let wildcard = loop.value.tokenKind == .wildcard
            let name = loop.name
            let binding = loop.value.positionAfterSkippingLeadingTrivia
            let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
            guard binding.utf8Offset < start, end <= bytes.count else { return nil }
            var preview = bytes
            preview.replaceSubrange(start..<end, with: name.utf8)
            if wildcard {
                preview.replaceSubrange(binding.utf8Offset...binding.utf8Offset, with: name.utf8)
            }
            let offset = start + (wildcard ? name.utf8.count - 1 : 0)
            guard let source = String(bytes: preview, encoding: .utf8) else { return nil }
            let token = TokenSyntax.identifier(name, leadingTrivia: .spaces(offset))
            let verified = SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) {
                token.localDeclaration(in: $0, arguments: $1) == binding &&
                    SourceKitExpressionTypes(file: $0, compilerArguments: $1)[offset..<offset + name.utf8.count] == type
            }
            return verified ? name : nil
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Read]()

        override func visitPost(_ node: ForStmtSyntax) {
            guard let loop = Loop(node) else { return }
            for statement in node.body.statements {
                if let result = statement.item.as(ReturnStmtSyntax.self)?.expression,
                   let read = Read(result, loop: loop) {
                    candidates.append(read)
                }
                if let variable = statement.item.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                   variable.modifiers.isEmpty, let binding = variable.bindings.onlyElement,
                   binding.accessorBlock == nil, let value = binding.initializer?.value,
                   let read = Read(value, loop: loop) {
                    candidates.append(read)
                }
            }
        }
    }
}

private extension TokenSyntax {
    func localDeclaration(in path: URL, arguments: [String]) -> AbsolutePosition? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64 else { return nil }
        return AbsolutePosition(utf8Offset: Int(offset))
    }
}
