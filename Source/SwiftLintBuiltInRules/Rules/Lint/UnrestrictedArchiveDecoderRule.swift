import Foundation
import SwiftLintCore
import SwiftSyntax

struct UnrestrictedArchiveDecoderRule: AnalyzerRule {
    var configuration = UnrestrictedArchiveDecoderConfiguration()

    static let description = RuleDescription(
        identifier: "unrestricted_archive_decoder",
        name: "Unrestricted Network Archive Decoder",
        description: "Use secure coding and concrete allowed classes when decoding externally supplied keyed archives",
        rationale: """
            Foundation's legacy top-level decoding entry points do not require a set of allowed classes.
            Use the secure decoding API and specify concrete classes throughout the object graph. The
            analyzer also checks attempts to disable secure coding on a reader of external bytes and direct
            unrestricted reads from a fresh legacy reader. Modern readers can reject attempts to turn off
            secure coding. Register known external parameters and factories in external_data_inputs.
            Explicitly reviewed historical local migration methods may use local_migration_usrs for sources
            classified only by that project list. A proven network download still requires secure decoding.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc keep(_ input: Data) -> Data { input }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            @available(*, unavailable)
            func review(_ sample: Data) throws {
                let reader = try NSKeyedUnarchiver(forReadingFrom: sample)
                reader.↓requiresSecureCoding = false
            }
            """.asExample(configuration: ["external_data_inputs": ["main.review(_:).sample"]],
                          testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(path: path, arguments: compilerArguments)
        visitor.walk(tree)
        return visitor.uses.compactMap { use -> StyleViolation? in
            guard let match = use.resolve(in: visitor.sources),
                  visitor.sources.isExternalData(match.bytes, configured: configuration.externalDataInputs)
            else { return nil }
            if !configuration.localMigrationUSRs.isEmpty, !visitor.sources.isNetworkData(match.bytes),
               let method = enclosingMethod(match.token),
               let symbol = ResolvedSymbolPath(at: method.name, in: path, compilerArguments: compilerArguments),
               configuration.localMigrationUSRs.contains(symbol.preciseIdentifier) {
                return nil
            }
            let location = Location(file: file, position: match.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: match.reason)
        }
    }

    private func enclosingMethod(_ token: TokenSyntax) -> FunctionDeclSyntax? {
        var node = token.parent
        while let scope = node {
            if let function = scope.as(FunctionDeclSyntax.self) {
                return function
            }
            if scope.is(InitializerDeclSyntax.self) || scope.is(AccessorDeclSyntax.self) {
                return nil
            }
            node = scope.parent
        }
        return nil
    }

    private final class Visitor: SyntaxVisitor {
        var sources: HTTPSDataSources
        var uses = [ExternalArchiveUse]()

        init(path: URL, arguments: [String]) {
            sources = HTTPSDataSources(path: path, arguments: arguments)
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: VariableDeclSyntax) { sources.record(node) }

        override func visitPost(_ node: OptionalBindingConditionSyntax) { sources.record(node) }

        override func visitPost(_ node: FunctionParameterSyntax) { sources.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let names = ["unarchiveObject", "unarchiveTopLevelObjectWithData", "decodeObject"]
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               names.contains(member.declName.baseName.text) {
                uses.append(.call(node, member))
            }
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if node.operator.is(AssignmentExprSyntax.self),
               let member = node.leftOperand.as(MemberAccessExprSyntax.self),
               member.declName.baseName.text == "requiresSecureCoding" {
                uses.append(.setting(member, node.rightOperand))
            }
        }
    }
}
