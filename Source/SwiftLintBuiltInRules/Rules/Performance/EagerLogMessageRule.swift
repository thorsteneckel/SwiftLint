import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct EagerLogMessageRule: AnalyzerRule {
    var configuration = EagerLogMessageConfiguration()

    private static let exampleConfig = ["deferable_functions": ["main.render()"]]

    static let description = RuleDescription(
        identifier: "eager_log_message",
        name: "Eager Log Message",
        description: "Defer expensive message construction to the logger",
        rationale: """
            List deterministic, side-effect-free formatting functions in `deferable_functions` using their
            qualified declaration paths or compiler USRs. Select work that may be delayed or omitted.
            Keep snapshots of time or mutable state outside this list.

            SwiftLog evaluates message autoclosures according to the active log level. Apple's Logger
            provides typed OSLog interpolation with privacy and formatting options. Inline the one-use
            formatting expression at its original interpolation position, preserving these options.
            """,
        kind: .performance,
        nonTriggeringExamples: [
            #"""
            import os
            func render() -> String { "message" }
            func log(_ logger: Logger) { logger.info("\(render(), privacy: .private)") }
            """#.asExample(configuration: exampleConfig, testOnLinux: false, testOnWindows: false),
        ],
        triggeringExamples: [
            #"""
            import os
            func render() -> String { "message" }
            func log(_ logger: Logger) {
                let ↓text = render()
                logger.info("\(text, privacy: .private)")
            }
            """#.asExample(configuration: exampleConfig, testOnLinux: false, testOnWindows: false),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let functions = configuration.deferableFunctions
        guard functions.isNotEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard candidate.hasLazyMessage(types: types, path: path, arguments: compilerArguments),
                  let work = ResolvedSymbolPath(at: candidate.work, in: path, compilerArguments: compilerArguments),
                  work.components.count == 2,
                  functions.contains(work.preciseIdentifier) ||
                    functions.contains(work.components.joined(separator: ".")),
                  candidate.preservesCall(work, file: file, path: path, arguments: compilerArguments, types: types)
            else { return nil }
            let reason = "Evaluate this formatting call inside the log message and preserve its interpolation options"
            let location = Location(file: file, position: candidate.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ block: CodeBlockSyntax) {
            let pairs = zip(block.statements, block.statements.dropFirst()).compactMap { Candidate($0, next: $1) }
            guard pairs.isNotEmpty else { return }
            var uses = [Substring: Int]()
            for token in block.tokens(viewMode: .sourceAccurate) {
                guard case .identifier = token.tokenKind else { continue }
                uses[Self.spelling(token), default: 0] += 1
            }
            candidates += pairs.filter { uses[Self.spelling($0.name)] == 2 }
        }

        private static func spelling(_ token: TokenSyntax) -> Substring {
            let text = token.text[...]
            return text.count > 1 && text.first == "`" && text.last == "`" ? text.dropFirst().dropLast() : text
        }
    }

    private struct Candidate {
        let item: CodeBlockItemSyntax
        let name: TokenSyntax
        let value: ExprSyntax
        let work: TokenSyntax
        let member: MemberAccessExprSyntax
        let message: ExprSyntax
        let use: TokenSyntax
        let interpolation: ExpressionSegmentSyntax?

        init?(_ item: CodeBlockItemSyntax, next: CodeBlockItemSyntax) {
            guard let declaration = item.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                  declaration.modifiers.isEmpty, declaration.bindingSpecifier.tokenKind == .keyword(.let),
                  let binding = declaration.bindings.onlyElement, let value = binding.initializer?.value,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let work = Self.work(in: value), let call = next.item.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  let message = call.arguments.first(where: { $0.label == nil })?.expression ?? call.arguments
                    .first(where: { $0.label?.text == "message" })?.expression else { return nil }
            let interpolation = Self.singleInterpolation(in: message)
            guard let use = (interpolation?.expressions.first?.expression ?? message)
                .as(DeclReferenceExprSyntax.self)?.baseName, use.text == name.text else { return nil }
            self.item = item
            self.name = name
            self.value = value
            self.work = work
            self.member = member
            self.message = message
            self.use = use
            self.interpolation = interpolation
        }

        private static func singleInterpolation(in value: ExprSyntax) -> ExpressionSegmentSyntax? {
            value.as(StringLiteralExprSyntax.self)?.segments
                .compactMap { $0.as(ExpressionSegmentSyntax.self) }.onlyElement
        }

        private static func work(in value: ExprSyntax) -> TokenSyntax? {
            let interpolation = singleInterpolation(in: value)
            let expression = interpolation?.expressions.onlyElement?.expression ?? value
            guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  call.additionalTrailingClosures.isEmpty, call.arguments.allSatisfy({ isLiteral($0.expression) })
            else { return nil }
            return call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName
        }

        private static func isLiteral(_ value: ExprSyntax) -> Bool {
            value.is(IntegerLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) ||
                value.as(StringLiteralExprSyntax.self)?.segments.allSatisfy { $0.is(StringSegmentSyntax.self) } == true
        }

        private static func interpolationType(_ field: ExpressionSegmentSyntax, types: SourceKitExpressionTypes)
            -> String? {
            let token = field.leftParen
            let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
            return types[start..<token.endPositionBeforeTrailingTrivia.utf8Offset]
        }

        func hasLazyMessage(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            let logger = member.declName.baseName
            guard let target = ResolvedSymbolPath(at: logger, in: path, compilerArguments: arguments),
                  target.components.count == 3, target.components[1] == "Logger" else { return false }
            switch (target.components[0], types[message]) {
            case ("Logging", "Logging.Logger.Message"):
                return target.declarationText?.contains("message: @autoclosure () -> Message") == true
            case ("os", "os.OSLogMessage"):
                guard let interpolation, interpolation.expressions.first?.label == nil,
                      ResolvedSymbolPath(at: logger, in: path, compilerArguments: arguments,
                                         requiringSystem: true) != nil
                else { return false }
                return Self.interpolationType(interpolation, types: types)?.hasPrefix("(@autoclosure ") == true
            default: return false
            }
        }

        func preservesCall(
            _ work: ResolvedSymbolPath,
            file: SwiftLintFile,
            path: URL,
            arguments: [String],
            types: SourceKitExpressionTypes
        ) -> Bool {
            guard let original = types[value], let read = use.parent?.as(DeclReferenceExprSyntax.self),
                  types[read] == original, let function = types[member], let messageType = types[message],
                  let target = ResolvedSymbolPath(at: member.declName.baseName, in: path, compilerArguments: arguments)
            else { return false }
            let start = use.positionAfterSkippingLeadingTrivia.utf8Offset
            var bytes = Array(file.contents.utf8)
            let replacement = value.trimmedDescription.utf8
            bytes.replaceSubrange(start..<use.endPositionBeforeTrailingTrivia.utf8Offset, with: replacement)
            let from = item.positionAfterSkippingLeadingTrivia.utf8Offset
            for index in from..<item.endPositionBeforeTrailingTrivia.utf8Offset where ![10, 13].contains(bytes[index]) {
                bytes[index] = 32
            }
            guard let proposed = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: proposed)
            let relative = self.work.positionAfterSkippingLeadingTrivia.utf8Offset -
                value.positionAfterSkippingLeadingTrivia.utf8Offset
            let mapped = start + relative
            guard let formatter = tree.token(at: AbsolutePosition(utf8Offset: mapped)),
                  let logger = tree.token(at: member.declName.baseName.positionAfterSkippingLeadingTrivia),
                  let receiver = logger.parent?.parent?.as(MemberAccessExprSyntax.self),
                  let call = receiver.parent?.as(FunctionCallExprSyntax.self),
                  let arg = call.arguments.first(where: { $0.label == nil || $0.label?.text == "message" })
            else { return false }
            return path.withTypeCheckedBuffer(contents: proposed, compilerArguments: arguments) { virtual, inputs in
                let newTypes = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
                if let field = interpolation {
                    guard let prior = Self.interpolationType(field, types: types),
                          let after = Self.singleInterpolation(in: arg.expression),
                          Self.interpolationType(after, types: newTypes) == prior else { return false }
                }
                let newWork = ResolvedSymbolPath(at: formatter, in: virtual, compilerArguments: inputs)
                let newLogger = ResolvedSymbolPath(at: logger, in: virtual, compilerArguments: inputs)
                return newWork?.preciseIdentifier == work.preciseIdentifier &&
                    newLogger?.preciseIdentifier == target.preciseIdentifier && newTypes[receiver] == function &&
                    newTypes[arg.expression] == messageType && newTypes[start..<(start + replacement.count)] == original
            }
        }
    }
}
