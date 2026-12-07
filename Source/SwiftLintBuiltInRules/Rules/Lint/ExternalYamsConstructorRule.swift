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
            This analyzer checks direct calls to Yams `load` when a configured external-source function supplies
            YAML and a configured constructor factory supplies a Yams Constructor with effectful tag handlers.
            Set `external_source_usrs` and `effectful_constructor_usrs` to exact SourceKit USRs. These lists are
            project assertions about provenance and effects, not automatic data-flow or effect analysis. Both lists
            are empty by default. Supported functions take no arguments and return String and Yams.Constructor,
            respectively. Calls must pass both functions directly to `load`, with an explicit resolver and
            constructor. SourceKit must resolve all three functions. Ambiguous or unavailable information is
            ignored. Ordinary parsing and YAMLDecoder are outside this check. Custom decoding effects and alias
            exhaustion are not assessed. The rule does not inspect YAML text or offer an automatic correction.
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
              let path = file.path, !compilerArguments.isEmpty else { return [] }
        let visitor = YamsLoadVisitor()
        let candidates = visitor.walk(tree: file.syntaxTree, handler: \.candidates)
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
