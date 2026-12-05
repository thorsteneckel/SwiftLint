import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InterpolatedFormatTemplateRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "interpolated_format_template",
        name: "Interpolated Format Template",
        description: "Pass dynamic strings as arguments when a Foundation API interprets its first string as a format",
        rationale: """
            Interpolating runtime text into a printf-style template allows its percent signs to become
            format directives when Foundation interprets the template. Use a fixed or localized template
            and pass the text separately. The analyzer follows immutable aliases of string parameters
            and templates and verifies the interpolation and Foundation declarations.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc f(_ s: String) { NSLog(\"value: %@\", s) }",
            #"func f(_ s: String) { print("value: \(s)") }"#,
        ]),
        triggeringExamples: #examples([
            #"""
            import Foundation
            func f(_ text: String) { NSLog(↓"message: \(text)") }
            """#,
            #"""
            import Foundation
            func f(_ text: String) {
                let template = "message: \(text)"
                _ = String(format: ↓template)
            }
            """#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let candidates = visitor.uses.compactMap { use -> (Use, StringLiteralExprSyntax)? in
            var visited = Set<Int>()
            guard let literal = visitor.constants.value(of: use.template, in: path, arguments: compilerArguments,
                                                        visited: &visited)?.as(StringLiteralExprSyntax.self),
                  literal.segments.contains(where: { $0.is(ExpressionSegmentSyntax.self) }),
                  use.reinterpretsFormat(path: path, args: compilerArguments) else { return nil }
            return (use, literal)
        }
        guard candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let appends = StandardStringInterpolation.standardAppends(
            in: file, path: path, compilerArguments: compilerArguments
        )
        return candidates.compactMap { use, literal in
            guard types[literal] == "Swift.String", literal.segments.contains(where: { element in
                guard let segment = element.as(ExpressionSegmentSyntax.self),
                      appends.contains(ByteCount(segment.leftParen.positionAfterSkippingLeadingTrivia)),
                      let arg = segment.expressions.onlyElement, arg.label == nil,
                      types[arg.expression] == "Swift.String" else { return false }
                return visitor.readsStringParameter(arg.expression, file: file, path: path, args: compilerArguments)
            }) else { return nil }
            let location = Location(file: file, position: use.template.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension InterpolatedFormatTemplateRule {
    struct Use {
        let template: ExprSyntax
        let function: TokenSyntax

        init?(_ call: FunctionCallExprSyntax) {
            guard !call.hasError, let first = call.arguments.first,
                  let function = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
            switch (function.text, first.label?.text) {
            case ("String", "format"), ("init", "format"), ("NSLog", nil), ("localizedStringWithFormat", nil): break
            default: return nil
            }
            template = first.expression
            self.function = function
        }

        func reinterpretsFormat(path: URL, args: [String]) -> Bool {
            guard let selected = StandardStringInterpolation.symbol(at: function, path: path, compilerArguments: args)
            else { return false }
            return ([selected] + selected.secondarySymbols).contains { symbol in
                guard symbol.moduleName == "Foundation", symbol.value["key.is_system"]?.isEqualTo(true) == true,
                      let usr = symbol.symbolIdentifier else { return false }
                switch function.text {
                case "NSLog": return usr == "s:10Foundation5NSLogyySS_s7CVarArg_pdtF"
                case "localizedStringWithFormat":
                    return usr == "s:SS10FoundationE25localizedStringWithFormatyS2S_s7CVarArg_pdtFZ"
                default: return usr.hasPrefix("s:SS10FoundationE6format")
                }
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var uses = [Use]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let use = Use(node) {
                uses.append(use)
            }
        }

        func readsStringParameter(_ expr: ExprSyntax, file: SwiftLintFile, path: URL, args: [String]) -> Bool {
            var current = expr
            var visited = Set<Int>()
            while let reference = current.as(DeclReferenceExprSyntax.self)?.baseName {
                if let binding = constants.initializer(for: reference, in: path, arguments: args) {
                    guard visited.insert(binding.offset).inserted else { return false }
                    current = binding.expression
                } else {
                    let info = StandardStringInterpolation.symbol(at: reference, path: path, compilerArguments: args)
                    guard info?.kind == "source.lang.swift.ref.var.local",
                          path.matchesSourceKitFilePath(info?.value["key.filepath"] as? String),
                          let offset = info?.value["key.offset"] as? Int64,
                          let name = file.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset)))
                    else { return false }
                    return name.parent?.is(FunctionParameterSyntax.self) == true
                }
            }
            return false
        }
    }
}
