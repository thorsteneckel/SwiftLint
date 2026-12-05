import SwiftLintCore
import SwiftSyntax

struct TypedLocalKVCPropertyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "typed_local_kvc_property",
        name: "Typed Local KVC Property",
        description: "Use a typed Swift property when a fixed local KVC key selects the same dynamic accessor",
        rationale: """
            A fixed key on a file-private final NSObject can name its stored @objc dynamic property.
            A typed access keeps compiler checking and the dynamic accessor used for KVO. Retain KVC where
            callers need dynamic keys, validation, custom lookup order, collection operators, untyped bridging
            or nil handling for scalar storage.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            private final class Record: NSObject {
                @objc dynamic var name: String?
                func read(_ key: String) -> String? { value(forKey: key) as? String }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            private final class Record: NSObject {
                @objc dynamic var name: String?
                func read() -> String? { self.↓value(forKey: "name") as? String }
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
        let finder = LocalKVCVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let source = LocalKVCSource(
            path: path, arguments: compilerArguments, types: types, bytes: Array(file.contents.utf8)
        )
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(in: source, classes: finder.classes, extensions: finder.extensions)
            else { return nil }
            let position = candidate.method.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Access the dynamic property \(candidate.target) directly")
        }
    }
}

private final class LocalKVCVisitor: SyntaxVisitor {
    var candidates = [LocalKVCAccess]()
    var extensions = [ExtensionDeclSyntax]()
    var classes = [ClassDeclSyntax]()

    override func visitPost(_ node: ClassDeclSyntax) { classes.append(node) }

    override func visitPost(_ node: ExtensionDeclSyntax) { extensions.append(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if let match = LocalKVCAccess(node) {
            candidates.append(match)
        }
    }
}
