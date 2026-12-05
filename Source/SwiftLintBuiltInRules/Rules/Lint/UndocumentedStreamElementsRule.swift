import SwiftLintCore

struct UndocumentedStreamElementsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "undocumented_stream_elements",
        name: "Undocumented Stream Elements",
        description: "Describe the elements emitted by a public async stream",
        rationale: """
            A caller of a public AsyncStream or AsyncThrowingStream should know what each element represents.
            For example, “Emits a location after each significant movement” describes the result without a
            particular documentation heading. The analyzer recognizes missing comments and comments that
            only repeat generic stream terminology in English or German. It accepts other prose and leaves
            inherited contracts to the declaration that defines them.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            /// Yields audio frames from the microphone.
            public func frames() -> AsyncStream<Int> { fatalError() }
            """,
        ]),
        triggeringExamples: #examples([
            """
            public func ↓frames() -> AsyncStream<Int> { fatalError() }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let functions = PublicFunctionDocumentation.collect(
            in: file, arguments: compilerArguments, configuration: configuration,
            returnNames: ["AsyncStream", "AsyncThrowingStream"]
        )
        return functions.compactMap { function in
            guard let stream = function.result.first, let id = stream.preciseIdentifier,
                  ["AsyncStream": "s:ScS", "AsyncThrowingStream": "s:Scs"][stream.spelling] == id,
                  !function.lines.isEmpty || function.renderedXML == nil,
                  function.lines.allSatisfy(Self.onlyNamesTheStream) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: function.position))
        }
    }

    private static func onlyNamesTheStream(_ line: String) -> Bool {
        let words = line.lowercased().split { !$0.isLetter }.joined(separator: " ")
        return words.isEmpty || genericDescriptions.contains(words)
    }

    private static let genericDescriptions: Set<String> = [
        "a stream",
        "an async stream",
        "an asynchronous stream",
        "an asyncthrowingstream",
        "an asyncstream",
        "returns a stream",
        "returns an async stream",
        "returns an asynchronous stream",
        "returns a throwing stream",
        "returns an asyncstream",
        "returns an asyncthrowingstream",
        "returns the stream",
        "the stream",
        "ein stream",
        "ein asynchroner stream",
        "gibt einen stream zurück",
        "liefert einen stream",
        "returns ein stream",
        "returns ein asynchroner stream",
    ]
}
