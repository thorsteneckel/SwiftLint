import SwiftLintCore
import SwiftSyntax

struct UndifferentiatedThrownErrorRule: AnalyzerRule {
    var configuration = UndifferentiatedThrownErrorConfiguration()

    static let description = RuleDescription(
        identifier: "undifferentiated_thrown_error",
        name: "Undifferentiated Thrown Error",
        description: "Throw an identifiable application error instead of constructing a placeholder error",
        rationale: """
            On Apple targets an NSError with an empty domain, zero code and no userInfo contains no
            application failure identity. Define a specific Error case or provide the documented NSError
            domain and code when calling an Objective-C API. Projects may list exact compiler USRs in
            generic_factory_usrs to restrict additional directly thrown factories. Function overloads and
            initializers have distinct USRs. Rethrown values, underlying errors and documented NSError
            identities retain their normal behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func persist() throws { throw NSError(domain: "com.example.document", code: 7) }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func persist() throws { throw ↓NSError(domain: "", code: 0, userInfo: nil) }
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
        let apple = AppleCompilerTarget.matches(compilerArguments)
        guard apple || !configuration.genericFactoryUSRs.isEmpty else { return [] }
        let finder = ThrownErrorVisitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            let reason: String
            if candidate.isConfigured(configuration.genericFactoryUSRs, path: path, arguments: compilerArguments) {
                reason = "Use a specific error instead of this configured generic factory"
            } else if apple, candidate.isEmptyNSError(
                constants: finder.constants, types: types, path: path, arguments: compilerArguments
            ) {
                reason = "Throw a specific Error case or supply a documented NSError domain and code"
            } else {
                return nil
            }
            let position = candidate.token.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: reason)
        }
    }
}

private final class ThrownErrorVisitor: SyntaxVisitor {
    var constants = FileLocalConstants()
    var candidates = [ThrownErrorFactory]()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: ThrowStmtSyntax) {
        if let match = ThrownErrorFactory(node) {
            candidates.append(match)
        }
    }
}
