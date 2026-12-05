import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct DeploymentIPAddressRule: AnalyzerRule {
    var configuration = DeploymentIPAddressConfiguration()

    static let description = RuleDescription(
        identifier: "deployment_ip_address",
        name: "Deployment IP Address",
        description: "Read a deployment-specific numeric client address from configuration",
        rationale: """
            A fixed address in an Apple Network connection or a SwiftNIO client bootstrap ties the client to
            one deployment. Prefer a configured host or a DNS name. List intentional numeric endpoints in
            `allowed_addresses`. IPv6 variants compare by address bytes. The rule skips loopback addresses,
            unspecified addresses, and SwiftPM's `Tests` directories.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            import Network
            let client = NWConnection(host: "localhost", port: 443, using: .tcp)
            """.asExample(testOnLinux: false, testOnWindows: false),
        ],
        triggeringExamples: [
            """
            import Network
            let client = NWConnection(host: ↓"192.0.2.17", port: 443, using: .tcp)
            """.asExample(testOnLinux: false, testOnWindows: false),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !path.pathComponents.contains("Tests") else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.clients.isNotEmpty else { return [] }
        let allowed = Set(configuration.allowedAddresses.compactMap(NumericIPAddress.init))
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let resolver = HostResolver(path: path, arguments: compilerArguments,
                                    constants: visitor.constants, types: types)
        return visitor.clients.compactMap { candidate -> StyleViolation? in
            guard let label = candidate.label, let target = resolver.symbol(label),
                  let host = resolver.host(candidate.expression, for: target),
                  let address = resolver.address(host.value), !address.isLoopback, !address.isUnspecified,
                  !allowed.contains(address) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: host.location))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var clients = [LabeledExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let first = node.arguments.first, let label = first.label,
                  ["host", "to"].contains(label.text) else { return }
            clients.append(first)
        }
    }

    private struct HostResolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants
        let types: SourceKitExpressionTypes

        func symbol(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
        }

        func host(
            _ expression: ExprSyntax, for target: [String]
        ) -> (value: ExprSyntax, location: AbsolutePosition)? {
            switch target {
            case ["Network", "NWConnection", "init(host:port:using:)"],
                 ["NIOPosix", "ClientBootstrap", "connect(host:port:)"]:
                return (expression, expression.positionAfterSkippingLeadingTrivia)
            case ["Network", "NWConnection", "init(to:using:)"]:
                guard let call = value(expression)?.as(FunctionCallExprSyntax.self),
                      let first = call.arguments.first, let label = first.label,
                      symbol(label) == ["Network", "NWEndpoint", "hostPort(host:port:)"] else { return nil }
                // Report this connection even if several connections share the same immutable endpoint.
                let anchor = expression.is(DeclReferenceExprSyntax.self) ? expression : first.expression
                return (first.expression, anchor.positionAfterSkippingLeadingTrivia)
            default:
                return nil
            }
        }

        func address(_ expression: ExprSyntax) -> NumericIPAddress? {
            guard let source = value(expression) else { return nil }
            if let literal = source.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                return NumericIPAddress(literal)
            }
            guard let call = source.as(FunctionCallExprSyntax.self),
                  let first = call.arguments.onlyElement else { return nil }
            guard let name = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName ??
                    call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let literal = value(first.expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            else { return nil }
            let target = symbol(name)
            let literalConversion = target == ["Network", "NWEndpoint", "Host"] &&
                types[first.expression] == "Network.NWEndpoint.Host"
            guard literalConversion || target == ["Network", "NWEndpoint", "Host", "init(_:)"] else { return nil }
            return NumericIPAddress(literal)
        }

        private func value(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }
    }
}
