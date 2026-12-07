import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ExternalYamsConstructorRule: AnalyzerRule {
    var configuration = ExternalYamsConstructorConfiguration()

    static let description = RuleDescription(
        identifier: "external_yams_constructor",
        name: "External Yams Constructor",
        description: "Review effectful Yams constructors used with external YAML",
        rationale: """
            Configure exact USRs for external sources, local constructor factories and effect sinks, plus the
            tag names whose handlers need review. The sink configuration is a project assertion about effects.
            The rule checks a local factory with a single scalar-map assignment and a direct handler call, then
            checks that the same map is passed to the Yams Constructor. It does not inspect external YAML or prove
            that a given tag occurs at runtime. Aliases, further map mutation, indirect handlers and other constructor
            shapes remain unverified. YAMLDecoder and custom decoding effects require separate analysis.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            "import Yams\nlet value = try Yams.load(yaml: \"answer: 42\")".asExample(
                testOnLinux: false, testOnWindows: false
            ),
        ],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    private static let yamsLoadUSR =
        "s:4Yams4load4yaml___ypSgSS_AA8ResolverCAA11ConstructorCAA6ParserC8EncodingOtKF"

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.externalSourceUSRs.isEmpty, !configuration.effectfulConstructorUSRs.isEmpty,
              !configuration.effectSinkUSRs.isEmpty, !configuration.effectfulTags.isEmpty,
              let path = file.path, !compilerArguments.isEmpty else { return [] }
        let visitor = YamsLoadVisitor()
        let candidates = visitor.walk(tree: file.syntaxTree, handler: \.candidates)
        let factories = YamsLocalFactoryVisitor()
        let localFactories = factories.walk(tree: file.syntaxTree, handler: \.candidates)
        func info(at position: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
            try? Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            ).sendIfNotDisabled()
        }
        return candidates.compactMap { candidate in
            guard let load = info(at: candidate.load),
                  load["key.usr"] as? String == Self.yamsLoadUSR,
                  let source = info(at: candidate.source), let sourceUSR = source["key.usr"] as? String,
                  configuration.externalSourceUSRs.contains(sourceUSR),
                  let sourceType = source["key.typename"] as? String,
                  sourceType == "() -> String" || sourceType.hasSuffix(" -> () -> String"),
                  let factory = info(at: candidate.factory), let factoryUSR = factory["key.usr"] as? String,
                  configuration.effectfulConstructorUSRs.contains(factoryUSR),
                  factory["key.typeusr"] as? String == "$s4Yams11ConstructorCycD",
                  let factoryType = factory["key.typename"] as? String,
                  factoryType == "() -> Constructor" || factoryType.hasSuffix(" -> () -> Constructor") else {
                return nil
            }
            let matchingFactories = localFactories.filter { local in
                guard configuration.effectfulTags.contains(local.tag),
                      let declaration = info(at: local.factory), declaration["key.usr"] as? String == factoryUSR,
                      let defaultMap = info(at: local.defaultMap),
                      defaultMap["key.usr"] as? String ==
                        "s:4Yams11ConstructorC16defaultScalarMapSDyAA3TagC4NameVypSgAA4NodeO0D0VcGvpZ",
                      let constructor = info(at: local.constructor),
                      constructor["key.usr"] as? String == "s:4Yams11ConstructorC",
                      SourceKittenDictionary(constructor).secondarySymbols.contains(where: {
                          $0.moduleName == "Yams" && $0.value["key.usr"] as? String ==
                            "s:4Yams11ConstructorCyACSDyAA3TagC4NameVypSgAA4NodeO6ScalarVcG_" +
                            "SDyAghJ7MappingVcGSDyAghJ8SequenceVcGtcfc"
                      }),
                      let effect = info(at: local.effect), let effectUSR = effect["key.usr"] as? String,
                      configuration.effectSinkUSRs.contains(effectUSR),
                      let payload = info(at: local.payload),
                      payload["key.usr"] as? String == "s:4Yams4NodeO6ScalarV6stringSSvp",
                      let declarationMap = info(at: local.mapDeclaration),
                      let mapUSR = declarationMap["key.usr"] as? String,
                      declarationMap["key.typename"] as? String == "[Tag.Name : (Node.Scalar) -> Any?]",
                      let assignedMap = info(at: local.mapAssignment), assignedMap["key.usr"] as? String == mapUSR,
                      let returnedMap = info(at: local.mapReturn), returnedMap["key.usr"] as? String == mapUSR
                else { return false }
                return true
            }
            guard matchingFactories.count == 1 else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.load)))
        }
    }
}

private final class YamsLoadVisitor: SyntaxVisitor {
    private(set) var candidates: [(load: AbsolutePosition, source: AbsolutePosition, factory: AbsolutePosition)] = []

    init() { super.init(viewMode: .sourceAccurate) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.arguments.count >= 3, node.arguments.count <= 4,
              let load = name(of: node.calledExpression), load.text == "load" else { return }
        let args = Array(node.arguments)
        guard args[0].label?.text == "yaml", args[1].label == nil, args[2].label == nil,
              let source = functionName(in: args[0].expression),
              let factory = functionName(in: args[2].expression) else { return }
        candidates.append((load.positionAfterSkippingLeadingTrivia, source.positionAfterSkippingLeadingTrivia,
                           factory.positionAfterSkippingLeadingTrivia))
    }

    private func functionName(in expression: ExprSyntax) -> TokenSyntax? {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil else { return nil }
        return name(of: call.calledExpression)
    }

    private func name(of expression: ExprSyntax) -> TokenSyntax? {
        expression.as(DeclReferenceExprSyntax.self)?.baseName
            ?? expression.as(MemberAccessExprSyntax.self)?.declName.baseName
    }
}

/// Recognizes only one unaliased scalar-map assignment in a local three-statement factory.
private final class YamsLocalFactoryVisitor: SyntaxVisitor {
    struct Candidate {
        let tag: String
        let factory: AbsolutePosition
        let defaultMap: AbsolutePosition
        let constructor: AbsolutePosition
        let effect: AbsolutePosition
        let payload: AbsolutePosition
        let mapDeclaration: AbsolutePosition
        let mapAssignment: AbsolutePosition
        let mapReturn: AbsolutePosition
    }

    private(set) var candidates: [Candidate] = []

    init() { super.init(viewMode: .sourceAccurate) }

    override func visitPost(_ node: FunctionDeclSyntax) {
        guard !node.hasError, node.signature.parameterClause.parameters.isEmpty,
              let body = node.body, body.statements.count == 3 else { return }
        let statements = Array(body.statements)
        guard let variable = statements[0].item.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var), variable.attributes.isEmpty,
              variable.bindings.count == 1,
              let binding = variable.bindings.first,
              binding.accessorBlock == nil,
              let map = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let initial = binding.initializer?.value.as(MemberAccessExprSyntax.self),
              initial.declName.baseName.text == "defaultScalarMap",
              initial.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Constructor",
              let expression = statements[1].item.as(SequenceExprSyntax.self), expression.elements.count == 3 else {
            return
        }
        let elements = Array(expression.elements)
        guard let subscriptCall = elements[0].as(SubscriptCallExprSyntax.self),
              elements[1].is(AssignmentExprSyntax.self),
              let assigned = subscriptCall.calledExpression.as(DeclReferenceExprSyntax.self),
              assigned.baseName.text == map.text, subscriptCall.arguments.count == 1,
              let literal = subscriptCall.arguments.first?.expression.as(StringLiteralExprSyntax.self),
              literal.openingPounds == nil, literal.segments.count == 1,
              let segment = literal.segments.first?.as(StringSegmentSyntax.self),
              segment.content.text.hasPrefix("!"), !segment.content.text.contains("\\"),
              let closure = elements[2].as(ClosureExprSyntax.self), closure.signature == nil,
              closure.statements.count == 1,
              let call = closure.statements.first?.item.as(FunctionCallExprSyntax.self),
              let effect = call.calledExpression.as(DeclReferenceExprSyntax.self), call.arguments.count == 1,
              call.trailingClosure == nil,
              let payload = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
              payload.declName.baseName.text == "string",
              payload.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "$0",
              let returned = statements[2].item.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self),
              let constructor = returned.calledExpression.as(DeclReferenceExprSyntax.self),
              constructor.baseName.text == "Constructor", returned.arguments.count == 1,
              let returnedMap = returned.arguments.first?.expression.as(DeclReferenceExprSyntax.self),
              returnedMap.baseName.text == map.text else { return }
        candidates.append(Candidate(tag: segment.content.text, factory: node.name.positionAfterSkippingLeadingTrivia,
                                    defaultMap: initial.declName.baseName.positionAfterSkippingLeadingTrivia,
                                    constructor: constructor.baseName.positionAfterSkippingLeadingTrivia,
                                    effect: effect.baseName.positionAfterSkippingLeadingTrivia,
                                    payload: payload.declName.baseName.positionAfterSkippingLeadingTrivia,
                                    mapDeclaration: map.positionAfterSkippingLeadingTrivia,
                                    mapAssignment: assigned.baseName.positionAfterSkippingLeadingTrivia,
                                    mapReturn: returnedMap.baseName.positionAfterSkippingLeadingTrivia))
    }
}
