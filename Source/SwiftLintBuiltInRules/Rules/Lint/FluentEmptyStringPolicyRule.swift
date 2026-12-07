import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct FluentEmptyStringPolicyRule: AnalyzerRule {
    var configuration = FluentEmptyStringPolicyConfiguration()

    static let description = RuleDescription(
        identifier: "fluent_empty_string_policy",
        name: "Fluent Empty String Policy",
        description: "Review selected optional Fluent string fields under an explicit empty-value policy",
        rationale: """
            This analyzer checks only fields whose exact SourceKit USRs appear in `equivalent_field_usrs`.
            Adding a field asserts that the project treats nil and the empty string as equivalent for that field.
            The list is empty by default. It checks written `@OptionalField` attributes that SourceKit resolves to
            FluentKit's Fields.OptionalField in a class that directly declares FluentKit.Model, and fields declared
            as `String?`, `Swift.String?` or
            `Optional<String>`. Unknown symbols, other wrappers, required strings and optional nonstrings are skipped.
            Inherited, extension-based and indirect model conformances are not inferred. Schema, existing data
            and application semantics require separate review. No correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            "struct Model { var nickname: String? }".asExample(testOnLinux: false, testOnWindows: false),
        ],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.equivalentFieldUSRs.isEmpty, let path = file.path, !compilerArguments.isEmpty else {
            return []
        }
        let visitor = OptionalFluentStringVisitor()
        let candidates = visitor.walk(tree: file.syntaxTree, handler: \.candidates)
        func info(at position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        return candidates.compactMap { candidate in
            guard let model = info(at: candidate.model),
                  model["key.usr"] as? String == "s:9FluentKit5ModelP",
                  model["key.modulename"] as? String == "FluentKit",
                  let wrapper = info(at: candidate.wrapper),
                  wrapper["key.usr"] as? String == "s:9FluentKit6FieldsPAAE13OptionalFielda",
                  let field = info(at: candidate.field), let usr = field["key.usr"] as? String,
                  configuration.equivalentFieldUSRs.contains(usr),
                  field["key.typeusr"] as? String == "$sSSSgD" else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.field)))
        }
    }
}

final class OptionalFluentStringVisitor: SyntaxVisitor {
    private(set) var candidates: [(model: AbsolutePosition, wrapper: AbsolutePosition, field: AbsolutePosition)] = []

    init() { super.init(viewMode: .sourceAccurate) }

    override func visitPost(_ node: VariableDeclSyntax) {
        guard let member = node.parent?.as(MemberBlockItemSyntax.self),
              let list = member.parent?.as(MemberBlockItemListSyntax.self),
              let block = list.parent?.as(MemberBlockSyntax.self),
              let model = block.parent?.as(ClassDeclSyntax.self),
              let inheritance = model.inheritanceClause?.inheritedTypes,
              let modelToken = inheritance.compactMap({ inherited -> TokenSyntax? in
                  if let name = inherited.type.as(IdentifierTypeSyntax.self)?.name, name.text == "Model" {
                      return name
                  }
                  if let name = inherited.type.as(MemberTypeSyntax.self)?.name, name.text == "Model" {
                      return name
                  }
                  return nil
              }).first,
              !node.hasError, node.bindings.count == 1, let binding = node.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let type = binding.typeAnnotation?.type, isOptionalString(type) else { return }
        for attribute in node.attributes {
            guard let attribute = attribute.as(AttributeSyntax.self),
                  let wrapper = attribute.attributeName.as(IdentifierTypeSyntax.self)?.name,
                  wrapper.text == "OptionalField" else { continue }
            candidates.append((modelToken.positionAfterSkippingLeadingTrivia,
                               wrapper.positionAfterSkippingLeadingTrivia, name.positionAfterSkippingLeadingTrivia))
        }
    }

    private func isOptionalString(_ type: TypeSyntax) -> Bool {
        if let optional = type.as(OptionalTypeSyntax.self) {
            return isString(optional.wrappedType)
        }
        guard let optional = type.as(IdentifierTypeSyntax.self), optional.name.text == "Optional",
              let arguments = optional.genericArgumentClause?.arguments, arguments.count == 1,
              let wrapped = arguments.first?.argument.as(TypeSyntax.self) else { return false }
        return isString(wrapped)
    }

    private func isString(_ type: TypeSyntax) -> Bool {
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return identifier.name.text == "String" && identifier.genericArgumentClause == nil
        }
        guard let member = type.as(MemberTypeSyntax.self), member.name.text == "String",
              member.genericArgumentClause == nil,
              let base = member.baseType.as(IdentifierTypeSyntax.self) else { return false }
        return base.name.text == "Swift" && base.genericArgumentClause == nil
    }
}
