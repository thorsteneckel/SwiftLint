import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct NetworkJSONClassSelectionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "network_json_class_selection",
        name: "Network JSON Class Selection",
        description: "Decode network JSON using an explicit mapping from type identifiers to permitted classes",
        rationale: """
            Treat a JSON type identifier as a value in your wire format. Map its permitted variants to concrete
            types before constructing an object. This analyzer checks straight-line decoders that pass a string
            field from a network JSON dictionary to Foundation's runtime class lookup and then call the selected
            initializer through a protocol or open class metatype.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nstruct Record: Decodable { let type: String }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            protocol WireRecord: AnyObject { init() }
            func read() throws -> WireRecord? {
                let url = URL(string: "https://example.invalid/fixture")!
                let data = try Data(contentsOf: url)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let name = object["type"] as? String,
                      let model = ↓NSClassFromString(name) as? WireRecord.Type else { return nil }
                return model.init()
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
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
        let visitor = Visitor(path: path, arguments: compilerArguments)
        visitor.walk(tree)
        guard visitor.hasClassLookup, visitor.constructions.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let lookup = NetworkJSONLookup(sources: visitor.sources)
        return visitor.constructions.compactMap { call in
            guard let token = lookup.classNameLookup(usedBy: call) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sources: HTTPSDataSources
        var constructions = [FunctionCallExprSyntax]()
        var hasClassLookup = false

        init(path: URL, arguments: [String]) {
            sources = HTTPSDataSources(path: path, arguments: arguments)
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: VariableDeclSyntax) { sources.record(node) }

        override func visitPost(_ node: OptionalBindingConditionSyntax) { sources.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if node.calledExpression.lastToken(viewMode: .sourceAccurate)?.text == "NSClassFromString" {
                hasClassLookup = true
            }
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.text == "init", member.base?.is(DeclReferenceExprSyntax.self) == true {
                constructions.append(node)
            }
        }
    }
}

private struct NetworkJSONLookup {
    let sources: HTTPSDataSources

    func classNameLookup(usedBy call: FunctionCallExprSyntax) -> TokenSyntax? {
        var used = Set<Int>()
        guard call.arguments.isEmpty, call.trailingClosure == nil, let preceding = NetworkJSONPrelude(before: call),
              let factory = call.calledExpression.as(MemberAccessExprSyntax.self), let base = factory.base,
              let narrowing = value(base, used: &used)?.as(AsExprSyntax.self),
              let metatype = narrowing.type.as(MetatypeTypeSyntax.self),
              let target = metatype.baseType.lastToken(viewMode: .sourceAccurate), isOpenTarget(target),
              let selection = value(narrowing.expression, used: &used)?.as(FunctionCallExprSyntax.self),
              let lookup = selection.calledExpression.lastToken(viewMode: .sourceAccurate),
              lookup.text == "NSClassFromString", systemUSR(lookup) == "c:@F@NSClassFromString",
              let identifier = selection.arguments.onlyElement?.expression,
              let data = networkJSONBytes(for: identifier, used: &used), sources.isNetworkData(data),
              preceding.dependsOnlyOnCheckedInputs(data: data, used: used, declarationOffset: declarationOffset),
              cursor(factory.declName.baseName)?["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor")
                == true else { return nil }
        return lookup
    }

    private func networkJSONBytes(for field: ExprSyntax, used: inout Set<Int>) -> ExprSyntax? {
        guard var projection = value(field, used: &used) else { return nil }
        if let cast = projection.as(AsExprSyntax.self) {
            guard let type = cast.type.lastToken(viewMode: .sourceAccurate), systemUSR(type) == "s:SS",
                  let origin = value(cast.expression, used: &used) else { return nil }
            projection = origin
        }
        guard let field = projection.as(SubscriptCallExprSyntax.self),
              field.arguments.onlyElement?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil,
              systemUSR(field.leftSquare) == "s:SDyq_Sgxcip",
              let container = value(field.calledExpression, used: &used) else { return nil }
        if let cast = container.as(AsExprSyntax.self) {
            guard let dictionary = cast.type.as(DictionaryTypeSyntax.self), isJSONValue(dictionary.value),
                  let key = dictionary.key.lastToken(viewMode: .sourceAccurate), systemUSR(key) == "s:SS",
                  let decoded = value(cast.expression, used: &used)?.as(FunctionCallExprSyntax.self),
                  let method = decoded.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  systemUSR(method) == "c:objc(cs)NSJSONSerialization(cm)JSONObjectWithData:options:error:",
                  let input = decoded.arguments.onlyElement, input.label?.text == "with" else { return nil }
            return input.expression
        }
        guard let decoded = container.as(FunctionCallExprSyntax.self), decoded.arguments.count == 2,
              let method = decoded.calledExpression.as(MemberAccessExprSyntax.self),
              let decoder = method.base?.as(FunctionCallExprSyntax.self), decoder.arguments.isEmpty,
              let type = decoder.calledExpression.lastToken(viewMode: .sourceAccurate),
              isFoundationSymbol(type, named: ["JSONDecoder"]),
              isFoundationSymbol(method.declName.baseName, named: ["JSONDecoder", "decode(_:from:)"]),
              let metatype = decoded.arguments.first?.expression.as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.text == "self", let literal = metatype.base?.as(DictionaryExprSyntax.self),
              case let .elements(elements) = literal.content, let element = elements.onlyElement,
              let key = element.key.lastToken(viewMode: .sourceAccurate), systemUSR(key) == "s:SS",
              let value = element.value.lastToken(viewMode: .sourceAccurate), systemUSR(value) == "s:SS",
              let input = decoded.arguments.last, input.label?.text == "from" else { return nil }
        return input.expression
    }

    private func isFoundationSymbol(_ token: TokenSyntax, named path: [String]) -> Bool {
        guard let components = sources.symbol(token)?.components, let module = components.first,
              ["Foundation", "FoundationEssentials"].contains(module) else { return false }
        return components.dropFirst().elementsEqual(path)
    }

    private func value(_ expression: ExprSyntax, used: inout Set<Int>) -> ExprSyntax? {
        var current = expression
        while true {
            if let attempt = current.as(TryExprSyntax.self) {
                current = attempt.expression
            } else if let binding = current.as(DeclReferenceExprSyntax.self)?.baseName {
                guard let origin = sources.constants.initializer(for: binding, in: sources.path,
                                                                 arguments: sources.arguments),
                      used.insert(origin.offset).inserted else { return nil }
                current = origin.expression
            } else {
                return current
            }
        }
    }

    private func isJSONValue(_ type: TypeSyntax) -> Bool {
        if type.trimmedDescription == "Any" {
            return true
        }
        guard let token = type.lastToken(viewMode: .sourceAccurate) else { return false }
        return systemUSR(token) == "s:SS"
    }

    private func isOpenTarget(_ token: TokenSyntax) -> Bool {
        guard let info = cursor(token) else { return false }
        if info["key.kind"]?.isEqualTo("source.lang.swift.ref.protocol") == true {
            return true
        }
        return info["key.kind"]?.isEqualTo("source.lang.swift.ref.class") == true &&
            (info["key.annotated_decl"] as? String)?.contains("open class ") == true
    }

    private func systemUSR(_ token: TokenSyntax) -> String? {
        guard let info = cursor(token), info["key.is_system"]?.isEqualTo(true) == true else { return nil }
        return info["key.usr"] as? String
    }

    private func declarationOffset(_ token: TokenSyntax) -> Int? {
        guard let info = cursor(token), sources.path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64 else { return nil }
        return Int(offset)
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: sources.path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia),
            arguments: sources.arguments
        )
        return try? request.sendIfNotDisabled()
    }
}
