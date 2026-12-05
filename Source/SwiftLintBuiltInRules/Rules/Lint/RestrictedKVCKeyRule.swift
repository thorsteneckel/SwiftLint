import SwiftLintCore
import SwiftSyntax

struct RestrictedKVCKeyRule: AnalyzerRule {
    var configuration = RestrictedKVCKeyConfiguration()

    static let description = RuleDescription(
        identifier: "restricted_kvc_key",
        name: "Restricted KVC Key",
        description: "Use the public interface for a key restricted on this KVC receiver type",
        rationale: """
            Foundation looks up KVC keys at runtime, even when Swift access control would reject a direct use.
            Configure restricted_keys and permitted_keys as exact, module-qualified ReceiverType:key pairs.
            For example, restrict ExampleKit.Record:state. Both lists are empty by default.
            Documented public bindings in permitted_keys take precedence. With check_private_properties enabled,
            external reads and writes to a private stored @objc dynamic property of a file-private final NSObject
            are also checked. A private setter only restricts writes. A leading underscore alone is insufficient.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            private final class Record: NSObject { @objc dynamic var _label = "" }
            private func read(_ item: Record) -> Any? { item.value(forKey: "_label") }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            private final class Record: NSObject { @objc private dynamic var label: String = "" }
            private func read(_ item: Record) -> Any? { item.value(forKey: ↓"label") }
            """.asExample(configuration: ["check_private_properties": true], testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments),
              configuration.checkPrivateProperties || !configuration.restrictedKeys.isEmpty else { return [] }
        let finder = RestrictedKVCVisitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let source = RestrictedKVCSource(
            path: path, arguments: compilerArguments, types: types,
            constants: finder.constants, classes: finder.classes, extensions: finder.extensions
        )
        return finder.candidates.compactMap { candidate in
            guard let pair = candidate.restrictedKey(in: source, configuration: configuration) else { return nil }
            let position = candidate.keyExpression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Use the public interface for restricted KVC key '\(pair)'")
        }
    }
}

private final class RestrictedKVCVisitor: SyntaxVisitor {
    var classes = [ClassDeclSyntax]()
    var extensions = [ExtensionDeclSyntax]()
    var candidates = [RestrictedKVCAccess]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: ClassDeclSyntax) { classes.append(node) }

    override func visitPost(_ node: ExtensionDeclSyntax) { extensions.append(node) }

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if let match = RestrictedKVCAccess(node) {
            candidates.append(match)
        }
    }
}
