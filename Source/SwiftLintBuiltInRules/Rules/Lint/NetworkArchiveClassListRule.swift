import Foundation
import SwiftLintCore
import SwiftSyntax

struct NetworkArchiveClassListRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "network_archive_class_list",
        name: "Network Archive Class List",
        description: "Restrict the allowed classes for an HTTPS archive to the concrete classes its format needs",
        rationale: """
            Foundation permits secure-coding subclasses of each allowed class. Listing NSObject therefore
            admits unrelated classes throughout the decoded graph. This analyzer identifies a literal class
            list on NSKeyedUnarchiver and bytes read from a literal HTTPS endpoint with Data or URLSession.
            Select the classes for the expected format and test existing archives before migrating callers.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func field(_ archived: Data) throws -> Any? {
                try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self], from: archived)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func field() async throws -> Any? {
                let url = URL(string: "https://example.invalid/field")!
                let (data, _) = try await URLSession.shared.data(from: url)
                return try NSKeyedUnarchiver.unarchivedObject(ofClasses: [↓NSObject.self], from: data)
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
        let visitor = Visitor(path: path, arguments: compilerArguments)
        visitor.walk(file.syntaxTree)
        guard visitor.decoders.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let sources = visitor.sources
        return visitor.decoders.compactMap { decoder in
            guard sources.symbol(decoder.method)?.components ==
                ["Foundation", "NSKeyedUnarchiver", "unarchivedObject(ofClasses:from:)"],
                sources.isHTTPSData(decoder.bytes),
                let root = decoder.rootClasses.first(where: { token in
                    sources.symbol(token)?.preciseIdentifier == "c:objc(cs)NSObject"
                }) else { return nil }
            let location = Location(file: file, position: root.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sources: HTTPSDataSources
        var decoders = [ArchiveDecoder]()

        init(path: URL, arguments: [String]) {
            sources = HTTPSDataSources(path: path, arguments: arguments)
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: OptionalBindingConditionSyntax) {
            sources.record(node)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            sources.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let decoder = ArchiveDecoder(node) {
                decoders.append(decoder)
            }
        }
    }
}

private struct ArchiveDecoder {
    let method: TokenSyntax
    let bytes: ExprSyntax
    let rootClasses: [TokenSyntax]

    init?(_ call: FunctionCallExprSyntax) {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              method.text == "unarchivedObject", call.arguments.map({ $0.label?.text }) == ["ofClasses", "from"],
              let list = call.arguments.first?.expression.as(ArrayExprSyntax.self),
              let bytes = call.arguments.last?.expression else { return nil }
        rootClasses = list.elements.compactMap { element in
            guard let meta = element.expression.as(MemberAccessExprSyntax.self), meta.declName.baseName.text == "self",
                  let name = meta.base?.lastToken(viewMode: .sourceAccurate), name.text == "NSObject"
            else { return nil }
            return name
        }
        guard rootClasses.isNotEmpty else { return nil }
        self.method = method
        self.bytes = bytes
    }
}
