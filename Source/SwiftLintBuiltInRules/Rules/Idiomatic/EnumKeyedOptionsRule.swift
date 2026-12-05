import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct EnumKeyedOptionsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "enum_keyed_options",
        name: "Enum-Keyed Options",
        description: "Use the documented option enum as this dictionary's key type and omit its rawValue projections",
        rationale: """
            A private API can express its fixed options using the enum it already documents. This analyzer
            verifies that the keys of every literal argument and every subscript read come from that enum.
            It type-checks the new signature and callers together. Dynamic metadata, serialized dictionaries
            and public interfaces may require string keys.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            private enum Flag: String { case enabled, verbose }
            /// Reads the options described by `Flag`.
            private func enabled(_ options: [Flag: Bool]) -> Bool { options[.enabled] ?? false }
            private func demo() -> Bool { enabled([.verbose: true]) }
            """,
        ]),
        triggeringExamples: #examples([
            """
            private enum Flag: String { case enabled, verbose }
            /// Reads the options described by `Flag`.
            private func enabled(_ options: [↓String: Bool]) -> Bool { options[Flag.enabled.rawValue] ?? false }
            private func demo() -> Bool { enabled([Flag.verbose.rawValue: true]) }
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
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard finder.functions.isNotEmpty, finder.schemas.isNotEmpty, !finder.hasGeneratedUses,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let inputs = OptionsInputs(path: path, arguments: compilerArguments, types: types,
                                   bytes: Array(file.contents.utf8), references: finder.references)
        return finder.functions.compactMap { function in
            guard let schema = finder.schemas.first(where: { function.documents($0.name.text) }),
                  finder.excluded.isDisjoint(with: [function.name.text, schema.name.text, function.parameter.text]),
                  function.check(schema: schema, inputs: inputs) else { return nil }
            let location = Location(file: file, position: function.key.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var functions = [OptionsFunction]()
        var schemas = [OptionSchema]()
        var references = [String: [DeclReferenceExprSyntax]]()
        var excluded = Set<String>()
        var hasGeneratedUses = false

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let function = OptionsFunction(node) {
                functions.append(function)
            }
            if node.name.text == "==" {
                hasGeneratedUses = true
            }
        }

        override func visitPost(_ node: EnumDeclSyntax) {
            if let schema = OptionSchema(node) {
                schemas.append(schema)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            references[node.baseName.text, default: []].append(node)
        }

        override func visitPost(_ node: ExtensionDeclSyntax) { excluded.insert(node.extendedType.trimmedDescription) }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            excluded.formUnion(node.tokens(viewMode: .sourceAccurate).map(\.text))
        }

        override func visitPost(_: MacroExpansionExprSyntax) { hasGeneratedUses = true }

        override func visitPost(_: MacroExpansionDeclSyntax) { hasGeneratedUses = true }

        override func visitPost(_ node: AttributeSyntax) {
            if node.parent?.parent?.is(ImportDeclSyntax.self) != true {
                hasGeneratedUses = true
            }
        }
    }
}

private struct OptionSchema {
    let name: TokenSyntax
    let rawType: TokenSyntax
    var cases = [String: TokenSyntax]()

    init?(_ node: EnumDeclSyntax) {
        guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, node.attributes.isEmpty,
              ["private", "fileprivate"].contains(node.modifiers.onlyElement?.name.text),
              node.genericParameterClause == nil,
              let inherited = node.inheritanceClause?.inheritedTypes.onlyElement?.type.as(IdentifierTypeSyntax.self),
              inherited.name.text == "String" else { return nil }
        name = node.name
        rawType = inherited.name
        var values = Set<String>()
        for item in node.memberBlock.members {
            guard let group = item.decl.as(EnumCaseDeclSyntax.self), group.attributes.isEmpty else { return nil }
            for value in group.elements {
                guard value.parameterClause == nil else { return nil }
                let raw: String
                if let literal = value.rawValue {
                    guard let text = literal.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue
                    else { return nil }
                    raw = text
                } else {
                    raw = value.name.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
                }
                guard values.insert(raw).inserted else { return nil }
                cases[value.name.text] = value.name
            }
        }
        if cases.count < 2 {
            return nil
        }
    }
}

private struct OptionsFunction {
    let name: TokenSyntax
    let parameter: TokenSyntax
    let key: TokenSyntax
    let documentation: String

    init?(_ node: FunctionDeclSyntax) {
        guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              ["private", "fileprivate"].contains(node.modifiers.onlyElement?.name.text),
              node.attributes.isEmpty, node.genericParameterClause == nil,
              let arg = node.signature.parameterClause.parameters.onlyElement, arg.defaultValue == nil,
              arg.modifiers.isEmpty, arg.attributes.isEmpty, let dictionary = arg.type.as(DictionaryTypeSyntax.self),
              let key = dictionary.key.as(IdentifierTypeSyntax.self)?.name, key.text == "String",
              dictionary.value.trimmedDescription == "Bool" else { return nil }
        documentation = node.leadingTrivia.compactMap { piece in
            switch piece {
            case let .docLineComment(text), let .docBlockComment(text): return text
            default: return nil
            }
        }.joined(separator: "\n")
        guard !documentation.isEmpty else { return nil }
        name = node.name
        parameter = arg.secondName ?? arg.firstName
        self.key = key
    }

    func documents(_ schema: String) -> Bool { documentation.contains("`" + schema + "`") }

    func check(schema: OptionSchema, inputs: OptionsInputs) -> Bool {
        let path = inputs.path
        let arguments = inputs.arguments
        guard schema.rawType.refersToStandardLibrarySymbol(named: "String", in: path, compilerArguments: arguments),
              let function = path.optionUSR(at: name.optionOffset, arguments: arguments),
              let binding = path.optionUSR(at: parameter.optionOffset, arguments: arguments) else { return false }
        var changes = OptionKeyChanges()
        for use in inputs.references[parameter.text, default: []] {
            guard let usr = path.optionUSR(at: use.baseName.optionOffset, arguments: arguments) else { return false }
            if usr == binding {
                guard let subscriptCall = use.parent?.as(SubscriptCallExprSyntax.self),
                      inputs.types[use] == "Swift.Dictionary<Swift.String, Swift.Bool>",
                      subscriptCall.leftSquare.refersToStandardLibrarySymbol(named: "subscript(_:)", in: path,
                                                                             compilerArguments: arguments),
                      let arg = subscriptCall.arguments.onlyElement, arg.label == nil,
                      let raw = OptionRawKey(arg.expression, schema: schema) else { return false }
                changes.keys.append(raw)
                changes.lookups.append(subscriptCall.leftSquare.optionOffset)
            }
        }
        guard changes.lookups.isNotEmpty else { return false }
        for use in inputs.references[name.text, default: []] {
            let offset = use.baseName.optionOffset
            guard let usr = path.optionUSR(at: offset, arguments: arguments) else { return false }
            if usr != function {
                changes.others.append((offset, usr))
                continue
            }
            guard changes.recordArgument(of: use, schema: schema, types: inputs.types) else { return false }
            changes.calls.append(offset)
        }
        return changes.verify(function: self, schema: schema, inputs: inputs)
    }
}

private struct OptionRawKey {
    let schema: TokenSyntax
    let declared: TokenSyntax
    let selected: TokenSyntax
    let suffix: Range<Int>

    init?(_ expression: ExprSyntax, schema: OptionSchema) {
        guard let raw = expression.as(MemberAccessExprSyntax.self), raw.declName.baseName.text == "rawValue",
              let member = raw.base?.as(MemberAccessExprSyntax.self),
              let type = member.base?.as(DeclReferenceExprSyntax.self),
              type.baseName.text == schema.name.text, let declared = schema.cases[member.declName.baseName.text]
        else { return nil }
        self.schema = type.baseName
        self.declared = declared
        selected = member.declName.baseName
        suffix = raw.period.optionOffset..<raw.endPositionBeforeTrailingTrivia.utf8Offset
    }
}

private struct OptionsInputs {
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes
    let bytes: [UInt8]
    let references: [String: [DeclReferenceExprSyntax]]
}

private struct OptionKeyChanges {
    var calls = [Int]()
    var lookups = [Int]()
    var others = [(Int, String)]()
    var keys = [OptionRawKey]()

    mutating func recordArgument(
        of use: DeclReferenceExprSyntax, schema: OptionSchema, types: SourceKitExpressionTypes
    ) -> Bool {
        guard let call = use.parent?.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
              let literal = argument.expression.as(DictionaryExprSyntax.self),
              types[literal] == "Swift.Dictionary<Swift.String, Swift.Bool>",
              let elements = literal.content.as(DictionaryElementListSyntax.self), elements.isNotEmpty
        else { return false }
        let rawKeys = elements.compactMap { OptionRawKey($0.key, schema: schema) }
        guard rawKeys.count == elements.count, Set(rawKeys.map(\.selected.text)).count == rawKeys.count
        else { return false }
        keys += rawKeys
        return true
    }

    func verify(function: OptionsFunction, schema: OptionSchema, inputs: OptionsInputs) -> Bool {
        let path = inputs.path
        let arguments = inputs.arguments
        func original(_ offset: Int) -> String? { path.optionUSR(at: offset, arguments: arguments) }
        guard calls.isNotEmpty, let enumUSR = original(schema.name.optionOffset) else { return false }
        var revised = inputs.bytes
        for key in keys {
            guard original(key.schema.optionOffset) == enumUSR, let declared = original(key.declared.optionOffset),
                  original(key.selected.optionOffset) == declared else { return false }
            revised.replaceSubrange(key.suffix, with: repeatElement(UInt8(32), count: key.suffix.count))
        }
        let start = function.key.optionOffset
        let end = function.key.endPositionBeforeTrailingTrivia.utf8Offset
        revised.replaceSubrange(start..<end, with: schema.name.text.utf8)
        guard let contents = String(bytes: revised, encoding: .utf8) else { return false }
        func moved(_ offset: Int) -> Int {
            offset < end ? offset : offset + schema.name.text.utf8.count - (end - start)
        }
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            func updated(_ offset: Int) -> String? { virtual.optionUSR(at: moved(offset), arguments: inputs) }
            guard let changed = updated(function.name.optionOffset), updated(start) == enumUSR,
                  calls.allSatisfy({ updated($0) == changed }), others.allSatisfy({ updated($0.0) == $0.1 })
            else { return false }
            return lookups.allSatisfy { offset in
                let token = TokenSyntax.leftSquareToken().with(\.leadingTrivia, .spaces(moved(offset)))
                return token.refersToStandardLibrarySymbol(named: "subscript(_:)", in: virtual,
                                                           compilerArguments: inputs)
            }
        }
    }
}

private extension TokenSyntax {
    var optionOffset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }
}

private extension URL {
    func optionUSR(at offset: Int, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled())?["key.usr"] as? String
    }
}
