import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RepeatedArrayMembershipRule: AnalyzerRule {
    var configuration = RepeatedArrayMembershipConfiguration()

    static let description = RuleDescription(
        identifier: "repeated_array_membership",
        name: "Repeated Array Membership",
        description: "Consider a stored Set for a constant selection used only in repeated membership checks",
        rationale: """
            A private, once-initialized Set can avoid linear searches over a reused selection. The analyzer
            inspects all indexed accesses to a private global or static literal array of standard integers or
            strings. It checks every contains call again with the proposed Set type. Ordering, iteration,
            other consumers and custom search implementations exempt the declaration. Set minimum_elements
            and minimum_uses from measured workload costs. The number of call sites is a review threshold.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "private let allowed = [1, 2]; func valid(_ value: Int) -> Bool { allowed.contains(value) }",
        ]),
        triggeringExamples: #examples([
            """
            private let ↓allowed = [1, 2, 3, 4, 5, 6, 7, 8]
            func valid(_ a: Int, _ b: Int, _ c: Int) -> Bool {
                allowed.contains(a) && allowed.contains(b) && allowed.contains(c)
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let candidates = visitor.candidates.filter {
            $0.literal.elements.count >= max(2, configuration.minimumElements) &&
                !visitor.conditionalNames.contains(Identifier($0.name)?.name ?? $0.name.text)
        }
        guard candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let index = Self.references(in: file, path: path, arguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.compactMap { candidate in
            guard let element = candidate.elementType(types),
                  let symbol = path.member(at: candidate.name.positionAfterSkippingLeadingTrivia.utf8Offset,
                                           arguments: compilerArguments),
                  let usr = symbol.symbolIdentifier, let kind = symbol.kind,
                  ["source.lang.swift.decl.var.global", "source.lang.swift.decl.var.static"].contains(kind),
                  let uses = index[usr], uses.count >= max(2, configuration.minimumUses) else { return nil }
            let methods = uses.compactMap { receiver in visitor.calls[receiver].map { (receiver, $0) } }
            guard methods.count == uses.count,
                  candidate.permitsSet(of: element, calls: methods, file: file,
                                       path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.name.positionAfterSkippingLeadingTrivia)
            let reason = "Measure a stored Set for this selection used by \(uses.count) membership call sites"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private static func references(
        in file: SwiftLintFile, path: URL, arguments: [String]
    ) -> [String: Set<Int>]? {
        let request = Request.index(file: path.filepath, arguments: arguments)
        guard let data = try? request.sendIfNotDisabled(), data["key.entities"] != nil else { return nil }
        var references = [String: Set<Int>]()
        let entries = SourceKittenDictionary(data).traverseEntitiesDepthFirst { _, entity -> SourceKittenDictionary? in
            guard let kind = entity.kind, ["source.lang.swift.ref.var.global", "source.lang.swift.ref.var.static"]
                .contains(kind) else { return nil }
            return entity
        }
        for entity in entries {
            guard let usr = entity.symbolIdentifier, let line = entity.line, let column = entity.column,
                  let byte = file.stringView.byteOffset(forLine: line, bytePosition: column) else { return nil }
            references[usr, default: []].insert(byte.value)
        }
        return references
    }
}

private extension RepeatedArrayMembershipRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()
        var calls = [Int: Int]()
        var conditionalNames = Set<String>()

        override func visitPost(_ node: VariableDeclSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  member.declName.baseName.text == "contains", node.trailingClosure == nil,
                  let argument = node.arguments.onlyElement, argument.label == nil,
                  let receiver = base.as(DeclReferenceExprSyntax.self)?.baseName ??
                      base.as(MemberAccessExprSyntax.self)?.declName.baseName else { return }
            calls[receiver.positionAfterSkippingLeadingTrivia.utf8Offset] =
                member.declName.baseName.positionAfterSkippingLeadingTrivia.utf8Offset
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditionalNames.formUnion(node.tokens(viewMode: .sourceAccurate).compactMap { Identifier($0)?.name })
        }
    }

    struct Candidate {
        let name: TokenSyntax
        let literal: ArrayExprSyntax
        let annotation: TypeSyntax?

        init?(_ declaration: VariableDeclSyntax) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty,
                  declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.private) }),
                  declaration.modifiers.allSatisfy({ ["private", "static"].contains($0.name.text) }),
                  let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let literal = binding.initializer?.value.as(ArrayExprSyntax.self) else { return nil }
            self.name = name
            self.literal = literal
            annotation = binding.typeAnnotation?.type
        }

        func elementType(_ types: SourceKitExpressionTypes) -> String? {
            guard let array = types[literal], array.hasPrefix("Swift.Array<Swift."), array.hasSuffix(">")
            else { return nil }
            let type = String(array.dropFirst("Swift.Array<Swift.".count).dropLast())
            if type == "String" {
                return literal.elements.allSatisfy {
                    $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
                } ? type : nil
            }
            let integers = ["Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64"]
            guard integers.contains(type),
                  literal.elements.allSatisfy({ $0.expression.is(IntegerLiteralExprSyntax.self) }) else { return nil }
            return type
        }

        func permitsSet(
            of element: String,
            calls: [(receiver: Int, method: Int)],
            file: SwiftLintFile,
            path: URL,
            arguments: [String]
        ) -> Bool {
            let arrayContains = "s:STsSQ7ElementRpzrlE8containsySbABF"
            guard calls.allSatisfy({ call in
                let symbol = path.member(at: call.method, arguments: arguments)
                guard symbol?.moduleName == "Swift", let usr = symbol?.symbolIdentifier else { return false }
                return usr == arrayContains || usr.hasPrefix(arrayContains + "::SYNTHESIZED::")
            }) else { return false }
            let after = name.endPositionBeforeTrailingTrivia.utf8Offset
            let start = annotation?.positionAfterSkippingLeadingTrivia.utf8Offset ?? after
            let end = annotation?.endPositionBeforeTrailingTrivia.utf8Offset ?? after
            let replacement = (annotation == nil ? ": " : "") + "Swift.Set<Swift." + element + ">"
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let definition = name.positionAfterSkippingLeadingTrivia.utf8Offset
                guard let usr = virtual.member(at: definition, arguments: inputs)?
                        .symbolIdentifier else { return false }
                func adjusted(_ position: Int) -> Int {
                    position < start ? position : position + replacement.utf8.count - (end - start)
                }
                return calls.allSatisfy { call in
                    let selected = virtual.member(at: adjusted(call.method), arguments: inputs)
                    return selected?.moduleName == "Swift" && selected?.symbolIdentifier == "s:Sh8containsySbxF" &&
                        virtual.member(at: adjusted(call.receiver), arguments: inputs)?.symbolIdentifier == usr
                }
            }
        }
    }
}

private extension URL {
    func member(at offset: Int, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
