import SwiftLintCore
import SwiftSyntax

struct ObsoleteTLSMinimumRule: AnalyzerRule {
    var configuration = ObsoleteTLSMinimumConfiguration()

    static let description = RuleDescription(
        identifier: "obsolete_tls_minimum",
        name: "Obsolete TLS Minimum",
        description: "Avoid explicitly setting the minimum TLS version below the project's supported floor",
        rationale: """
            RFC 8996 deprecates TLS 1.0 and 1.1. On Apple platforms, review explicit minimum settings on
            URLSessionConfiguration and the Security framework, including defaults forwarded by simple wrappers.
            The rule accepts TLS 1.2 and newer by default. Enable `require_tls_1_3` for a project that requires
            TLS 1.3. Keep any necessary compatibility exception at the dedicated, endpoint-specific configuration.

            The analyzer follows immutable version aliases and parameter defaults through straight-line configuration
            code. Conditional defaults, dynamic versions and App Transport Security property lists need separate review.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "enum Version { case legacy }; struct Transport { var minimum: Version = .legacy }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func configure(_ session: URLSessionConfiguration) {
                session.tlsMinimumSupportedProtocolVersion = .↓TLSv10
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let sources = TLSMinimumVersionSources(path: path, arguments: compilerArguments, constants: visitor.constants)
        var reported = Set<AbsolutePosition>()
        return visitor.settings.compactMap { setting in
            guard let sink = ResolvedSymbolPath(at: setting.sink, in: path, compilerArguments: compilerArguments),
                  sink.components == setting.expectedPath,
                  let source = sources.version(setting.value, usedIn: setting.statement),
                  let version = ResolvedSymbolPath(at: source.token, in: path, compilerArguments: compilerArguments),
                  version.components.count == 3, version.components[0] == "Security",
                  ["tls_protocol_version_t", "SSLProtocol"].contains(version.components[1]),
                  isBelowMinimum(version.components[2]), reported.insert(source.position).inserted else { return nil }
            let floor = configuration.requireTLS13 ? "1.3" : "1.2"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: source.position),
                                  reason: "Configure a minimum of TLS \(floor) or newer for this connection")
        }
    }

    private func isBelowMinimum(_ version: String) -> Bool {
        switch version {
        case "TLSv10", "TLSv11", "tlsProtocol1", "tlsProtocol1Only", "tlsProtocol11",
             "sslProtocol2", "sslProtocol3", "sslProtocol3Only":
            return true
        case "TLSv12", "tlsProtocol12":
            return configuration.requireTLS13
        default:
            return false
        }
    }
}

private extension ObsoleteTLSMinimumRule {
    struct Setting {
        let sink: TokenSyntax
        let expectedPath: [String]
        let value: ExprSyntax
        let statement: ExprSyntax
    }

    final class Visitor: SyntaxVisitor {
        private static let minimumSetters: Set<String> = [
            "sec_protocol_options_set_min_tls_protocol_version",
            "sec_protocol_options_set_tls_min_version",
            "SSLSetProtocolVersionMin",
        ]
        var settings = [Setting]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard node.operator.is(AssignmentExprSyntax.self),
                  let member = node.leftOperand.as(MemberAccessExprSyntax.self) else { return }
            let token = member.declName.baseName
            guard ["tlsMinimumSupportedProtocolVersion", "tlsMinimumSupportedProtocol"].contains(token.text)
            else { return }
            settings.append(Setting(sink: token, expectedPath: ["Foundation", "URLSessionConfiguration", token.text],
                                    value: node.rightOperand, statement: ExprSyntax(node)))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.arguments.count == 2, let value = node.arguments.last?.expression,
                  let token = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  Self.minimumSetters.contains(token.text) else { return }
            settings.append(Setting(sink: token, expectedPath: ["Security", token.text + "(_:_:)"],
                                    value: value, statement: ExprSyntax(node)))
        }
    }
}
