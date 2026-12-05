import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ArrayInterpolationInRegexRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "array_interpolation_in_regex",
        name: "Array Interpolation in Regex",
        description: "Choose an explicit regex construction when interpolating an array into a pattern",
        rationale: """
            Ordinary array interpolation emits brackets, separators and element descriptions. A regex
            engine then interprets that text as pattern syntax. For fixed literal alternatives, use a
            Swift RegexBuilder ChoiceOf block. For an ICU pattern, escape each literal element with
            NSRegularExpression.escapedPattern(for:) before joining alternatives. Use String(describing:)
            when the collection representation itself is intentional. Existing pattern components,
            custom interpolation and debug output have different contracts.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"func show(_ terms: [String]) { print("names: \(terms)") }"#,
            #"func f(_ text: String) throws { _ = try Regex("prefix\(text)") }"#,
        ]),
        triggeringExamples: #examples([
            #"func f(_ terms: [String]) throws { _ = try Regex("^\(↓terms)$") }"#,
            #"""
            import Foundation
            func f(_ words: [String]) throws {
                let pattern = "\(↓words)"
                _ = try NSRegularExpression(pattern: pattern)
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
        let patterns = visitor.uses.compactMap { use -> StringLiteralExprSyntax? in
            var visited = Set<Int>()
            let value = visitor.constants.value(
                of: use.pattern, in: path, arguments: compilerArguments, visited: &visited
            )
            guard let literal = value?.as(StringLiteralExprSyntax.self),
                  literal.segments.contains(where: { $0.is(ExpressionSegmentSyntax.self) }),
                  use.isRegexInitializer(path: path, arguments: compilerArguments) else { return nil }
            return literal
        }
        guard patterns.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let appends = StandardStringInterpolation.standardAppends(
            matching: "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11ConvertibleRzlF",
            in: file, path: path, compilerArguments: compilerArguments
        )
        var positions = Set<AbsolutePosition>()
        for pattern in patterns where types[pattern] == "Swift.String" {
            for element in pattern.segments {
                guard let segment = element.as(ExpressionSegmentSyntax.self),
                      let argument = segment.expressions.onlyElement,
                      argument.label == nil, let type = types[argument.expression], Self.arrayTypes.contains(type),
                      appends.contains(ByteCount(segment.leftParen.positionAfterSkippingLeadingTrivia)),
                      StandardStringInterpolation.symbol(at: segment.backslash, path: path,
                                                         compilerArguments: compilerArguments)?.symbolIdentifier ==
                          "s:SS19stringInterpolationSSs013DefaultStringB0V_tcfc" else { continue }
                positions.insert(argument.expression.positionAfterSkippingLeadingTrivia)
            }
        }
        return positions.sorted().map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private static let arrayTypes = Set((["String", "Substring", "Character", "Bool", "Float", "Double"] +
        ["Int", "UInt"].flatMap { prefix in ["", "8", "16", "32", "64", "128"].map { prefix + $0 } }
    ).map { "Swift.Array<Swift.\($0)>" })
}

private extension ArrayInterpolationInRegexRule {
    struct Use {
        let pattern: ExprSyntax
        let function: TokenSyntax
        let foundation: Bool

        init?(_ call: FunctionCallExprSyntax) {
            guard !call.hasError, call.trailingClosure == nil, let first = call.arguments.first,
                  first.expression.is(StringLiteralExprSyntax.self) || first.expression.is(DeclReferenceExprSyntax.self)
            else { return nil }
            let generic = call.calledExpression.as(GenericSpecializationExprSyntax.self)
            let callee = generic?.expression ?? call.calledExpression
            guard let name = callee.as(DeclReferenceExprSyntax.self)?.baseName ??
                callee.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
            switch first.label?.text {
            case nil:
                guard call.arguments.count == 1 ||
                    (call.arguments.count == 2 && call.arguments.last?.label?.text == "as")
                else { return nil }
                foundation = false
            case "pattern":
                guard call.arguments.count == 1 || (call.arguments.count == 2 && Self.hasEmptyOptions(call))
                else { return nil }
                foundation = true
            default:
                return nil
            }
            pattern = first.expression
            function = name
        }

        func isRegexInitializer(path: URL, arguments: [String]) -> Bool {
            guard let info = StandardStringInterpolation.symbol(at: function, path: path, compilerArguments: arguments)
            else { return false }
            return ([info] + info.secondarySymbols).contains { symbol in
                guard let usr = symbol.symbolIdentifier else { return false }
                if foundation {
                    return usr == "c:objc(cs)NSRegularExpression(im)initWithPattern:options:error:" ||
                        (symbol.kind == "source.lang.swift.ref.function.constructor" &&
                            symbol.moduleName == "Foundation" && symbol.name == "init(pattern:options:)" &&
                            symbol.value["key.is_system"]?.isEqualTo(true) == true &&
                            usr.hasPrefix("s:10Foundation19NSRegularExpressionC"))
                }
                return usr == "s:17_StringProcessing5RegexVA2A03AnyC6OutputVRszlEyACyAEGSSKcfc" ||
                    usr == "s:17_StringProcessing5RegexV_2asACyxGSS_xmtKcfc"
            }
        }

        private static func hasEmptyOptions(_ call: FunctionCallExprSyntax) -> Bool {
            guard let options = call.arguments.last, options.label?.text == "options" else { return false }
            return options.expression.as(ArrayExprSyntax.self)?.elements.isEmpty == true
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var uses = [Use]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let use = Use(node) {
                uses.append(use)
            }
        }
    }
}
