import SwiftLintCore
import SwiftSyntax

struct RepeatedLocalizedErrorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "repeated_localized_error",
        name: "Repeated Localized Error",
        description: "Define a stable application error and its repeated localized description in one place",
        rationale: """
            Matching NSError domains, codes and localization arguments at multiple throw sites identify a
            repeatable application error. Put the user-facing presentation in a typed error or a shared error
            factory. When callers observe NSError, keep the domain, numeric code and localized userInfo through
            CustomNSError. LocalizedError can provide the Swift-facing message. Leave server messages, technical
            diagnostics, different localization contexts and errors carrying underlying details intact.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func read() throws {
                throw NSError(domain: "com.example.reader", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: NSLocalizedString("Missing file", comment: "Reader alert"),
                ])
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func open() throws {
                throw NSError(domain: "com.example.reader", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: NSLocalizedString("Missing file", comment: "Reader alert"),
                ])
            }
            func retry() throws {
                throw ↓NSError(domain: "com.example.reader", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: NSLocalizedString("Missing file", comment: "Reader alert"),
                ])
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
        let finder = LocalizedThrowsVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard finder.candidates.count > 1 else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var groups = [LocalizedErrorThrow.Identity: [(TokenSyntax, LocalizedErrorThrow.Message?)]]()
        for candidate in finder.candidates {
            guard let (identity, message) = candidate.resolve(
                constants: finder.constants, types: types, path: path, arguments: compilerArguments
            ) else { continue }
            groups[identity, default: []].append((candidate.name, message))
        }
        let names = groups.values.flatMap { entries -> [TokenSyntax] in
            guard let message = entries.first?.1,
                  entries.allSatisfy({ $0.1?.arguments == message.arguments }) else { return [] }
            var seen: Set<AbsolutePosition> = [message.position]
            return entries.dropFirst().compactMap { name, next in
                guard let next, seen.insert(next.position).inserted else { return nil }
                return name
            }
        }
        return names.sorted { $0.position < $1.position }.map { name in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia))
        }
    }
}

private final class LocalizedThrowsVisitor: SyntaxVisitor {
    var candidates = [LocalizedErrorThrow]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: ThrowStmtSyntax) {
        if let match = LocalizedErrorThrow(node) {
            candidates.append(match)
        }
    }
}
