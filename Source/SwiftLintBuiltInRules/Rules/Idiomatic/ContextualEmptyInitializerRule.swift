import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ContextualEmptyInitializerRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "contextual_empty_initializer",
        name: "Contextual Empty Initializer",
        description: "Use the empty literal for an explicitly typed standard string, array or dictionary",
        rationale: """
            An explicit binding type can give an empty literal its intended meaning. This analyzer checks a
            zero-argument String, Array, Dictionary or contextual initializer and confirms that the literal has
            the same concrete Swift type. It preserves untyped bindings, custom initializers and comments. Enable
            this convention in projects that prefer literals for empty values.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "let text = String()",
            "let entries: [Int: String] = [:]",
            "let values: Set<Int> = .init()",
        ]),
        triggeringExamples: #examples([
            "let text: String = ↓String()",
            "let entries: [Int: String] = ↓.init()",
            "let values: [String] = ↓Array()",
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
        guard visitor.bindings.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.bindings.compactMap { binding in
            guard let literal = binding.literal(in: path, arguments: compilerArguments, types: types, bytes: bytes)
            else { return nil }
            let location = Location(file: file, position: binding.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Use the empty literal `\(literal)` for this binding")
        }
    }

    private final class Visitor: SyntaxVisitor {
        var bindings = [EmptyBinding]()

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.attributes.isEmpty, let binding = node.bindings.onlyElement,
                  let candidate = EmptyBinding(binding)
            else { return }
            bindings.append(candidate)
        }
    }
}

private struct EmptyBinding {
    let call: FunctionCallExprSyntax
    let type: EmptyType
    let initializer: TokenSyntax
    let constructorType: TokenSyntax?

    init?(_ binding: PatternBindingSyntax) {
        guard let annotation = binding.typeAnnotation?.type, let type = EmptyType(annotation),
              binding.pattern.is(IdentifierPatternSyntax.self), binding.accessorBlock == nil,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil, !call.hasError,
              call.tokens(viewMode: .sourceAccurate).allSatisfy({ !$0.leadingTrivia.containsComments &&
                  !$0.trailingTrivia.containsComments
              }) else { return nil }
        var ancestor = binding.parent
        while let current = ancestor {
            if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                current.asProtocol((any WithAttributesSyntax).self)?.attributes.isEmpty == false {
                return nil
            }
            ancestor = current.parent
        }
        self.call = call
        self.type = type
        let function = call.calledExpression
        if let member = function.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "init" {
            initializer = member.declName.baseName
            if let receiver = member.base {
                guard let name = receiver.emptyTypeName, name.text == type.name else { return nil }
                constructorType = name
            } else {
                constructorType = nil
            }
        } else {
            guard let name = function.emptyTypeName, name.text == type.name else { return nil }
            initializer = name
            constructorType = name
        }
    }

    func literal(in file: URL, arguments: [String], types: SourceKitExpressionTypes, bytes: [UInt8]) -> String? {
        guard let result = types[call], type.accepts(result),
              [constructorType, type.annotationName].compactMap(\.self).allSatisfy({ token in
                  let info = cursor(token, file: file, arguments: arguments)
                  return info?["key.is_system"]?.isEqualTo(true) == true &&
                      info?["key.usr"]?.isEqualTo(type.identifier) == true
              }), let symbol = cursor(initializer, file: file, arguments: arguments) else { return nil }
        let secondary = symbol["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        guard ([symbol] + secondary).contains(where: {
            $0["key.is_system"]?.isEqualTo(true) == true && $0["key.usr"]?.isEqualTo(type.initializer) == true
        }) else { return nil }
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        var edited = bytes
        edited.replaceSubrange(start..<end, with: type.literal.utf8)
        guard let contents = String(bytes: edited, encoding: .utf8) else { return nil }
        let same = file.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let replacementTypes = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
            return replacementTypes[start..<start + type.literal.utf8.count] == result
        }
        return same ? type.literal : nil
    }

    private func cursor(_ token: TokenSyntax, file: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}

private struct EmptyType {
    private static let specifications = [
        "Array": (nominal: "s:Sa", initializer: "s:S2ayxGycfc", literal: "[]"),
        "Dictionary": (nominal: "s:SD", initializer: "s:S2Dyxq_Gycfc", literal: "[:]"),
        "String": (nominal: "s:SS", initializer: "s:S2Sycfc", literal: "\"\""),
    ]

    let name: String
    let identifier: String
    let initializer: String
    let literal: String
    let annotationName: TokenSyntax?

    init?(_ annotation: TypeSyntax) {
        if annotation.is(ArrayTypeSyntax.self) {
            name = "Array"
            annotationName = nil
        } else if annotation.is(DictionaryTypeSyntax.self) {
            name = "Dictionary"
            annotationName = nil
        } else {
            if let member = annotation.as(MemberTypeSyntax.self),
               member.baseType.as(IdentifierTypeSyntax.self)?.name.text == "Swift" {
                annotationName = member.name
            } else {
                annotationName = annotation.as(IdentifierTypeSyntax.self)?.name
            }
            guard let annotationName else { return nil }
            name = annotationName.text
        }
        guard let spec = Self.specifications[name] else { return nil }
        identifier = spec.nominal
        initializer = spec.initializer
        literal = spec.literal
    }

    func accepts(_ result: String) -> Bool {
        name == "String" ? result == "Swift.String" : result.hasPrefix("Swift." + name + "<")
    }
}

private extension ExprSyntax {
    var emptyTypeName: TokenSyntax? {
        if let reference = `as`(DeclReferenceExprSyntax.self) {
            return reference.baseName
        }
        guard let member = `as`(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
        return member.declName.baseName
    }
}
