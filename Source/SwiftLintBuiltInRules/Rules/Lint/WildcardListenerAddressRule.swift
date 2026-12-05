import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct WildcardListenerAddressRule: AnalyzerRule {
    var configuration = WildcardListenerAddressConfiguration()

    static let description = RuleDescription(
        identifier: "wildcard_listener_address",
        name: "Wildcard Listener Address",
        description: "Choose an appropriate local address for a network listener",
        rationale: """
            A listener created with fresh Network parameters has no specific local address or interface.
            SwiftNIO also accepts explicit IPv4 and IPv6 wildcard addresses when binding a server.
            Review these listeners when a service should be local to the device or a particular interface.

            For an intentionally public service, list its fully qualified factory (for example
            `Service.Server.serve()`) in `public_listener_factories`. The analyzer follows a local
            Network parameter binding only across the immediately adjacent endpoint setup.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            import Network
            func listener(_ configured: NWParameters) throws -> NWListener {
                try NWListener(using: configured, on: 9000)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ],
        triggeringExamples: [
            """
            import Network
            func listener() throws -> NWListener { try NWListener(using: ↓.tcp, on: 9000) }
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.calls.compactMap { call -> StyleViolation? in
            guard let first = call.arguments.first, let label = first.label,
                  let target = resolver.symbol(label) else { return nil }
            switch target {
            case ["Network", "NWListener", "init(using:on:)"]:
                guard resolver.freshParameters(first.expression) || resolver.wildcardSetup(call, first.expression)
                else { return nil }
            case ["NIOPosix", "ServerBootstrap", "bind(host:port:)"]:
                guard resolver.wildcard(first.expression) else { return nil }
            default:
                return nil
            }
            if configuration.publicListenerFactories.isNotEmpty,
               let factory = resolver.owner(of: call), configuration.publicListenerFactories.contains(factory) {
                return nil
            }
            let location = Location(file: file, position: first.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let label = node.arguments.first?.label, ["using", "host"].contains(label.text) {
                calls.append(node)
            }
        }
    }

    private struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func symbol(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
        }

        func freshParameters(_ expression: ExprSyntax) -> Bool {
            guard let name = expression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  ["tcp", "udp", "tls", "dtls"].contains(name.text) else { return false }
            return symbol(name) == ["Network", "NWParameters", name.text]
        }

        func wildcard(_ expression: ExprSyntax) -> Bool {
            var seen = Set<Int>()
            guard let value = constants.value(of: expression, in: path, arguments: arguments, visited: &seen),
                  let text = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
            return NumericIPAddress(text)?.isUnspecified == true
        }

        func owner(of call: FunctionCallExprSyntax) -> String? {
            var ancestor = Syntax(call).parent
            while let node = ancestor {
                if let function = node.as(FunctionDeclSyntax.self) {
                    return symbol(function.name)?.joined(separator: ".")
                }
                ancestor = node.parent
            }
            return nil
        }

        func wildcardSetup(_ call: FunctionCallExprSyntax, _ expression: ExprSyntax) -> Bool {
            guard let reference = expression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = constants.initializer(for: reference, in: path, arguments: arguments),
                  freshParameters(binding.expression),
                  let item = standaloneItem(call), let list = item.parent?.as(CodeBlockItemListSyntax.self),
                  list.parent?.is(CodeBlockSyntax.self) == true, let index = list.index(of: item)
            else { return false }
            var preceding = list[..<index].reversed().makeIterator()
            guard let previous = preceding.next() else { return false }
            if declares(previous, at: binding.offset) {
                return true
            }
            guard let assignment = previous.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  let member = assignment.leftOperand.as(MemberAccessExprSyntax.self),
                  symbol(member.declName.baseName) == ["Network", "NWParameters", "requiredLocalEndpoint"],
                  let base = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                  constants.initializer(for: base, in: path, arguments: arguments)?.offset == binding.offset,
                  let endpoint = assignment.rightOperand.as(FunctionCallExprSyntax.self),
                  let host = endpoint.arguments.first, let label = host.label,
                  symbol(label) == ["Network", "NWEndpoint", "hostPort(host:port:)"], wildcard(host.expression),
                  let declaration = preceding.next() else { return false }
            return declares(declaration, at: binding.offset)
        }

        private func declares(_ item: CodeBlockItemSyntax, at offset: Int) -> Bool {
            let declaration = item.item.as(VariableDeclSyntax.self)
            let pattern = declaration?.bindings.onlyElement?.pattern.as(IdentifierPatternSyntax.self)
            return pattern?.identifier.positionAfterSkippingLeadingTrivia.utf8Offset == offset
        }

        private func standaloneItem(_ call: FunctionCallExprSyntax) -> CodeBlockItemSyntax? {
            var ancestor = Syntax(call).parent
            while let node = ancestor, !node.is(CodeBlockItemSyntax.self) {
                ancestor = node.parent
            }
            guard let item = ancestor?.as(CodeBlockItemSyntax.self) else { return nil }
            let value: ExprSyntax?
            if let assignment = item.item.as(InfixOperatorExprSyntax.self),
               assignment.operator.is(AssignmentExprSyntax.self),
               assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
                value = assignment.rightOperand
            } else {
                value = item.item.as(ReturnStmtSyntax.self)?.expression ??
                    item.item.as(VariableDeclSyntax.self)?.bindings.onlyElement?.initializer?.value ??
                    item.item.as(ExprSyntax.self)
            }
            let initializer = value?.as(TryExprSyntax.self)?.expression ?? value
            return initializer?.id == call.id ? item : nil
        }
    }
}
