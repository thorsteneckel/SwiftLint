import SwiftLintCore
import SwiftSyntax

struct ForwardedOptionalSelectorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "forwarded_optional_selector",
        name: "Forwarded Optional Selector",
        description: "Advertise the optional delegate selectors that this proxy forwards",
        rationale: """
            Cocoa delegates can check responds(to:) before sending an optional Objective-C message.
            NSObject can forward a message to another object without advertising that selector.
            When a private final proxy explicitly routes its declared optional callback to a strong target
            that implements it, include the same selector in the proxy's response policy.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            @objc private protocol Listener { @objc optional func refresh() }
            private final class Sink: NSObject, Listener { func refresh() {} }
            private final class Proxy: NSObject, Listener {
                let sink = Sink()
                override func forwardingTarget(for selector: Selector!) -> Any? {
                    if selector == #selector(Listener.refresh) { return sink }
                    return super.forwardingTarget(for: selector)
                }
                override func responds(to selector: Selector!) -> Bool {
                    super.responds(to: selector) || selector == #selector(Listener.refresh)
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            @objc private protocol Listener { @objc optional func refresh() }
            private final class Sink: NSObject, Listener { func refresh() {} }
            private final class Proxy: NSObject, Listener {
                let sink = Sink()
                override func forwardingTarget(for selector: Selector!) -> Any? {
                    if selector == #selector(Listener.↓refresh) { return sink }
                    return super.forwardingTarget(for: selector)
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree else { return [] }
        let finder = ProxyDeclarationVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.proxies.isEmpty, !finder.protocols.isEmpty else { return [] }
        let model = OptionalSelectorProxy(
            path: path, arguments: compilerArguments, classes: finder.classes, protocols: finder.protocols,
            extensions: finder.extensions, bytes: Array(file.contents.utf8)
        )
        return finder.proxies.flatMap { model.missingResponses(in: $0) }.map { token in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia),
                           reason: "Advertise the forwarded delegate callback '\(token.text)' in responds(to:)")
        }
    }
}

private final class ProxyDeclarationVisitor: SyntaxVisitor {
    var classes = [ClassDeclSyntax]()
    var proxies = [ClassDeclSyntax]()
    var protocols = [ProtocolDeclSyntax]()
    var extensions = [ExtensionDeclSyntax]()

    override func visitPost(_ node: ClassDeclSyntax) {
        classes.append(node)
        if node.memberBlock.members.contains(where: { member in
            member.decl.as(FunctionDeclSyntax.self)?.name.text == "forwardingTarget"
        }) {
            proxies.append(node)
        }
    }

    override func visitPost(_ node: ProtocolDeclSyntax) { protocols.append(node) }

    override func visitPost(_ node: ExtensionDeclSyntax) { extensions.append(node) }
}
