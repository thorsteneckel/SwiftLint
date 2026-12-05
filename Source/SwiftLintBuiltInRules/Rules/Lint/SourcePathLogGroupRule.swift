import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SourcePathLogGroupRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "source_path_log_group",
        name: "Source Path Log Group",
        description: "Use a stable subsystem or category to group log entries across builds",
        rationale: """
            A source checkout's absolute path can change between developer machines or CI workers. Using
            `#filePath` for the subsystem or category of Apple's Logger or OSLog can split the same component
            into different groups across builds. Choose a subsystem such as the app's bundle identifier
            and a category that names the component. A log message can still record its source location.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import OSLog
            let logger = Logger(subsystem: "com.example.app", category: "network")
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import OSLog
            let logger = Logger(subsystem: "com.example.app", ↓category: #filePath)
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(file: file, path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.labels.compactMap { label, expression in
            var visited = Set<SyntaxIdentifier>()
            guard resolver.hasSourcePath(expression, visited: &visited), resolver.isLogGroup(label) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: label.positionAfterSkippingLeadingTrivia))
        }
    }
}

private extension SourcePathLogGroupRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var labels = [(TokenSyntax, ExprSyntax)]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.arguments.map({ $0.label?.text }) == ["subsystem", "category"] else { return }
            for item in node.arguments {
                if let label = item.label {
                    labels.append((label, item.expression))
                }
            }
        }
    }

    final class Resolver {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants
        private lazy var standardAppends = StandardStringInterpolation.standardAppends(
            in: file, path: path, compilerArguments: arguments
        )

        init(file: SwiftLintFile, path: URL, arguments: [String], constants: FileLocalConstants) {
            self.file = file
            self.path = path
            self.arguments = arguments
            self.constants = constants
        }

        func isLogGroup(_ label: TokenSyntax) -> Bool {
            guard let symbol = resolved(label), symbol.count == 3,
                  ["os", "OSLog"].contains(symbol[0]), ["Logger", "OSLog"].contains(symbol[1]) else { return false }
            return symbol[2] == "init(subsystem:category:)"
        }

        func hasSourcePath(_ expression: ExprSyntax, visited: inout Set<SyntaxIdentifier>) -> Bool {
            guard visited.insert(expression.id).inserted else { return false }
            if let macro = expression.as(MacroExpansionExprSyntax.self) {
                return macro.macroName.text == "filePath"
            }
            if let reference = expression.as(DeclReferenceExprSyntax.self)?.baseName,
               let binding = constants.initializer(for: reference, in: path, arguments: arguments) {
                return hasSourcePath(binding.expression, visited: &visited)
            }
            if let item = expression.as(TupleExprSyntax.self)?.elements.onlyElement,
               item.label == nil, item.trailingComma == nil {
                return hasSourcePath(item.expression, visited: &visited)
            }
            if let binary = expression.as(InfixOperatorExprSyntax.self),
               let plus = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator, plus.text == "+",
               resolved(plus) == ["Swift", "String", "+(_:_:)"] {
                return hasSourcePath(binary.leftOperand, visited: &visited) ||
                    hasSourcePath(binary.rightOperand, visited: &visited)
            }
            if let literal = expression.as(StringLiteralExprSyntax.self) {
                return hasInterpolatedPath(literal, visited: &visited)
            }
            if let item = expression.as(FunctionCallExprSyntax.self)?.arguments.onlyElement, let label = item.label,
               ["describing", "reflecting"].contains(label.text),
               resolved(label) == ["Swift", "String", "init(" + label.text + ":)"] {
                return hasSourcePath(item.expression, visited: &visited)
            }
            return false
        }

        private func hasInterpolatedPath(
            _ literal: StringLiteralExprSyntax, visited: inout Set<SyntaxIdentifier>
        ) -> Bool {
            for part in literal.segments {
                guard let segment = part.as(ExpressionSegmentSyntax.self), let item = segment.expressions.onlyElement,
                      item.label == nil,
                      standardAppends.contains(ByteCount(segment.leftParen.positionAfterSkippingLeadingTrivia)),
                      let selected = StandardStringInterpolation.symbol(
                        at: segment.backslash, path: path, compilerArguments: arguments
                      ), selected.symbolIdentifier == "s:SS19stringInterpolationSSs013DefaultStringB0V_tcfc",
                      hasSourcePath(item.expression, visited: &visited) else { continue }
                return true
            }
            return false
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }
}
