import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct LiteralMetatypeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "literal_metatype",
        name: "Literal Metatype",
        description: "Refer to the known standard literal type directly in an unconstrained metatype binding",
        rationale: """
            Asking for the dynamic type of a plain standard literal produces its known metatype.
            The analyzer checks unannotated bindings, including homogeneous arrays and dictionaries
            with distinct string keys. Interpolation, custom literal types and contextual conversions
            can evaluate code or select a different type.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: Any) { let t = type(of: x); print(t) }",
            "func f() { let t: Any.Type = type(of: 1); print(t) }",
        ]),
        triggeringExamples: #examples([
            "func f() { let t = ↓type(of: 1); print(t) }",
            "func f() { let t = ↓Swift.type(of: [true, false]); print(t) }",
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
            guard let type = Self.literalType(candidate.literal, types: types, arguments: compilerArguments),
                  types[candidate.call] == type + ".Type",
                  candidate.isStandardQuery(path: path, arguments: compilerArguments),
                  candidate.verifies(type: type, contents: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Refer to `\(type).self` directly")
        }
    }
}

private extension LiteralMetatypeRule {
    static func literalType(_ expression: ExprSyntax, types: SourceKitExpressionTypes, arguments: [String]) -> String? {
        guard let resolved = types[expression] else { return nil }
        if expression.is(BooleanLiteralExprSyntax.self) {
            return resolved == "Swift.Bool" ? resolved : nil
        }
        if expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil {
            return resolved == "Swift.String" ? resolved : nil
        }
        if let integer = expression.as(IntegerLiteralExprSyntax.self), resolved == "Swift.Int" {
            let text = integer.literal.text.replacingOccurrences(of: "_", with: "")
            let bases = [("0b", 2), ("0o", 8), ("0x", 16)]
            let (prefix, radix) = bases.first { text.hasPrefix($0.0) } ?? ("", 10)
            guard let magnitude = UInt64(text.dropFirst(prefix.count), radix: radix),
                  RadixIntegerLiteral(text: String(magnitude, radix: 16), radix: 16, type: "Int",
                                      compilerArguments: arguments) != nil else { return nil }
            return resolved
        }
        if let float = expression.as(FloatLiteralExprSyntax.self), resolved == "Swift.Double" {
            let text = float.literal.text.replacingOccurrences(of: "_", with: "")
            return Double(text)?.isFinite == true ? resolved : nil
        }
        return collectionType(expression, resolved: resolved, types: types, arguments: arguments)
    }

    static func collectionType(
        _ expression: ExprSyntax,
        resolved: String,
        types: SourceKitExpressionTypes,
        arguments: [String]
    ) -> String? {
        let elements: [ExprSyntax]
        let prefix: String
        if let array = expression.as(ArrayExprSyntax.self) {
            elements = array.elements.map(\.expression)
            prefix = "Swift.Array<"
        } else if let dictionary = expression.as(DictionaryExprSyntax.self),
                  case let .elements(entries) = dictionary.content {
            let keys = entries.compactMap { entry -> String? in
                guard types[entry.key] == "Swift.String" else { return nil }
                return entry.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            }
            guard keys.count == entries.count, Set(keys).count == entries.count else { return nil }
            elements = entries.map(\.value)
            prefix = "Swift.Dictionary<Swift.String, "
        } else {
            return nil
        }
        let elementTypes = elements.compactMap { literalType($0, types: types, arguments: arguments) }
        guard let first = elementTypes.first, elementTypes.count == elements.count,
              elementTypes.allSatisfy({ $0 == first }), resolved == prefix + first + ">" else { return nil }
        return resolved
    }

    struct Candidate {
        let call: FunctionCallExprSyntax
        let function: TokenSyntax
        let literal: ExprSyntax

        func isStandardQuery(path: URL, arguments: [String]) -> Bool {
            let offset = ByteCount(function.positionAfterSkippingLeadingTrivia.utf8Offset)
            let query = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
            guard let info = try? query.sendIfNotDisabled() else { return false }
            return info["key.usr"]?.isEqualTo("s:s4type2ofq_x_tRi_zRi0_zr0_lF") == true
        }

        func verifies(type: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<call.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            var bytes = contents
            bytes.replaceSubrange(range, with: (type + ".self").utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let member = AbsolutePosition(utf8Offset: start + type.utf8.count + 1)
            let token = Parser.parse(source: source).token(at: member)
            guard let proposed = token?.parent?.parent?.as(MemberAccessExprSyntax.self) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: file.filepath, offset: ByteCount(start), arguments: args
                )
                guard let module = try? request.sendIfNotDisabled(),
                      module["key.kind"]?.isEqualTo("source.lang.swift.ref.module") == true,
                      module["key.name"]?.isEqualTo("Swift") == true else { return false }
                return SourceKitExpressionTypes(file: file, compilerArguments: args)[proposed] == type + ".Type"
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.trailingClosure == nil, !node.hasError,
                  let binding = node.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                  binding.typeAnnotation == nil, binding.pattern.is(IdentifierPatternSyntax.self),
                  let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                  let argument = node.arguments.onlyElement, argument.label?.text == "of",
                  let function = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  function.text == "type", node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(call: node, function: function, literal: argument.expression))
        }
    }
}
