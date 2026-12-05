import Foundation
import SwiftLintCore
import SwiftSyntax

struct URLConsumerSchemeRule: AnalyzerRule {
    var configuration = URLConsumerSchemeConfiguration()

    private static var exampleSettings: [String: any Sendable] {
        ["data_schemes": ["file"]]
    }

    static let description = RuleDescription(
        identifier: "url_consumer_scheme",
        name: "URL Consumer Scheme",
        description: "Verify that a URL's scheme is allowed for the API receiving it",
        rationale: """
            Configure the allowed schemes separately for URLSession requests and downloads (`network_schemes`),
            links opened by NSWorkspace or UIApplication (`application_schemes`), and Foundation Data reads
            (`data_schemes`). Empty sets leave that consumer category disabled. A network client might allow
            `https`, an application might also open its own deep links, and a local reader might allow only `file`.

            The analyzer checks statically constructed URLs and recognizes conditions on the same immutable URL,
            including scheme comparisons, a finite literal allowlist and `isFileURL`. Use an explicit check when
            a URL is constructed elsewhere. A scheme check establishes the transport or handler category only.
            Host and resource authorization remain separate project decisions.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func read(_ url: URL) throws -> Data? {
                guard url.isFileURL else { return nil }
                return try Data(contentsOf: url)
            }
            """.asExample(configuration: Self.exampleSettings),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func read(_ url: URL) throws -> Data {
                try Data(contentsOf: ↓url)
            }
            """.asExample(configuration: Self.exampleSettings),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let options = configuration
        guard !options.networkSchemes.isEmpty || !options.applicationSchemes.isEmpty || !options.dataSchemes.isEmpty,
              let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let evidence = URLSchemeEvidence(path: path, arguments: compilerArguments)
        evidence.walk(tree)
        guard !evidence.consumers.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return evidence.consumers.compactMap { call in
            guard let argument = call.arguments.first,
                  ["Foundation.URL", "FoundationEssentials.URL"].contains(types[argument.expression] ?? ""),
                  let token = argument.label?.text == "contentsOf" ? argument.label : call.calledExpression.lastToken(
                      viewMode: .sourceAccurate
                  ), let target = evidence.symbol(token)?.components else { return nil }
            let schemes = allowedSchemes(for: target)
            guard !schemes.isEmpty, !evidence.permits(argument.expression, at: call, schemes: schemes)
            else { return nil }
            let location = Location(file: file, position: argument.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: options.severity,
                                  location: location)
        }
    }

    private func allowedSchemes(for target: [String]) -> Set<String> {
        guard target.count == 3 else { return [] }
        let allowed: Set<String>
        switch (target[0], target[1]) {
        case ("Foundation", "URLSession"), ("FoundationNetworking", "URLSession"):
            let methods = [
                "data(from:delegate:)",
                "download(from:delegate:)",
                "dataTask(with:)",
                "downloadTask(with:)",
                "dataTask(with:completionHandler:)",
                "downloadTask(with:completionHandler:)",
            ]
            guard methods.contains(target[2]) else { return [] }
            allowed = configuration.networkSchemes
        case ("AppKit", "NSWorkspace") where target[2] == "open(_:)":
            allowed = configuration.applicationSchemes
        case ("UIKit", "UIApplication"):
            guard ["open(_:options:)", "open(_:options:completionHandler:)"].contains(target[2]) else { return [] }
            allowed = configuration.applicationSchemes
        case ("Foundation", "Data"), ("FoundationEssentials", "Data"):
            guard target[2] == "init(contentsOf:options:)" else { return [] }
            allowed = configuration.dataSchemes
        default: return []
        }
        return Set(allowed.map { $0.lowercased() })
    }
}
