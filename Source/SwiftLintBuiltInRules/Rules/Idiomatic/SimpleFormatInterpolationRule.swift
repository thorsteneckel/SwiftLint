import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SimpleFormatInterpolationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "simple_format_interpolation",
        name: "Simple Format Interpolation",
        description: "Use interpolation for a plain nonlocalized Foundation format with identical output",
        rationale: """
            A single string placeholder or an exact-width unadorned decimal conversion can use ordinary
            interpolation. The analyzer verifies the Foundation initializer, argument type and standard
            interpolation method. Keep localized, numbered, padded, signed and rounded formats when those
            formatting choices matter.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc f(_ n: Int32) -> String { return String(format: \"%04d\", n) }",
            "import Foundation\nfunc f(_ n: Int64) -> String { return String(format: \"%d\", n) }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nfunc f(_ n: Int32) -> String { return ↓String(format: \"count=%d\", n) }",
            "import Foundation\nfunc f(_ s: String) -> String { return ↓String(format: \"word: %@\", s) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let candidates = FoundationFormatLiteralCall.candidates(in: file).compactMap(Candidate.init)
        guard candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return candidates.compactMap { candidate in
            guard let type = types[candidate.value], types[candidate.call] == "Swift.String",
                  candidate.format.accepts(type: type, arguments: compilerArguments),
                  candidate.initializer.resolvesToFoundation(in: file, compilerArguments: compilerArguments),
                  candidate.verifies(type: type, contents: bytes, path: path, args: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension SimpleFormatInterpolationRule {
    struct Format {
        let prefix: String
        let suffix: String
        let specifier: String

        init?(_ literal: String) {
            guard literal.utf8.allSatisfy({ (32...126).contains($0) && $0 != 34 && $0 != 92 }) else { return nil }
            var input = literal[...]
            var text = ""
            var selected: (prefix: String, specifier: String)?
            while let next = input.first {
                if next != "%" {
                    text.append(input.removeFirst())
                } else if input.hasPrefix("%%") {
                    input = input.dropFirst(2)
                    text.append("%")
                } else {
                    guard selected == nil, let specifier = ["%lld", "%llu", "%ld", "%lu", "%d", "%u", "%@"]
                        .first(where: { input.hasPrefix($0) }) else { return nil }
                    selected = (text, specifier)
                    text = ""
                    input = input.dropFirst(specifier.count)
                }
            }
            guard let selected, selected.specifier != "%@" || selected.prefix.isNotEmpty || text.isNotEmpty
            else { return nil }
            (prefix, specifier, suffix) = (selected.prefix, selected.specifier, text)
        }

        func accepts(type: String, arguments: [String]) -> Bool {
            let exact = [
                "%@": "Swift.String",
                "%d": "Swift.Int32",
                "%u": "Swift.UInt32",
                "%lld": "Swift.Int64",
                "%llu": "Swift.UInt64",
            ]
            if let expected = exact[specifier] {
                return type == expected
            }
            guard let index = arguments.lastIndex(of: "-target"),
                  let target = arguments.dropFirst(index + 1).first, target.contains("-apple-") else { return false }
            return type == (specifier == "%ld" ? "Swift.Int" : "Swift.UInt")
        }
    }

    struct Candidate {
        let initializer: FoundationFormatLiteralCall
        let format: Format
        let call: FunctionCallExprSyntax
        let value: DeclReferenceExprSyntax

        init?(_ initializer: FoundationFormatLiteralCall) {
            guard let format = Format(initializer.literal), let arg = initializer.arguments.onlyElement,
                  arg.label == nil, let value = arg.expression.as(DeclReferenceExprSyntax.self),
                  let call = arg.parent?.parent?.as(FunctionCallExprSyntax.self), Self.isStringDestination(call),
                  Self.isStaticCallee(call.calledExpression), call.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.initializer = initializer
            self.format = format
            self.call = call
            self.value = value
        }

        private static func isStaticCallee(_ expr: ExprSyntax) -> Bool {
            if let name = expr.as(DeclReferenceExprSyntax.self) {
                return name.baseName.text == "String"
            }
            guard let member = expr.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "String",
                  let module = member.base?.as(DeclReferenceExprSyntax.self) else { return false }
            return module.baseName.text == "Swift"
        }

        private static func isStringDestination(_ call: FunctionCallExprSyntax) -> Bool {
            if let binding = call.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty {
                return binding.typeAnnotation == nil ||
                    ["String", "Swift.String"].contains(binding.typeAnnotation?.type.trimmedDescription ?? "")
            }
            guard call.parent?.is(ReturnStmtSyntax.self) == true else { return false }
            var parent = call.parent
            while let node = parent {
                if node.is(ClosureExprSyntax.self) || node.is(AccessorDeclSyntax.self) {
                    return false
                }
                if let function = node.as(FunctionDeclSyntax.self) {
                    let result = function.signature.returnClause?.type.trimmedDescription
                    return result == "String" || result == "Swift.String"
                }
                parent = node.parent
            }
            return false
        }

        private func symbol(_ offset: Int, path: URL, args: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: args
            )
            return (try? request.sendIfNotDisabled()).flatMap { $0["key.usr"] as? String }
        }

        func verifies(type: String, contents: [UInt8], path: URL, args: [String]) -> Bool {
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let extent = start..<call.endPositionBeforeTrailingTrivia.utf8Offset
            let valuePosition = value.positionAfterSkippingLeadingTrivia.utf8Offset
            guard extent.upperBound <= contents.count, let original = symbol(valuePosition, path: path, args: args)
            else { return false }
            let prefix = "\"" + format.prefix + "\\"
            let operand = value.trimmedDescription
            let literal = prefix + "(" + operand + ")" + format.suffix + "\""
            func modified(_ replacement: String) -> String? {
                var bytes = contents
                bytes.replaceSubrange(extent, with: replacement.utf8)
                return String(bytes: bytes, encoding: .utf8)
            }
            guard let source = modified(literal) else { return false }
            let operandStart = start + prefix.utf8.count + 1
            guard SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args, check: { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[start..<(start + literal.utf8.count)] == "Swift.String" &&
                    types[operandStart..<(operandStart + operand.utf8.count)] == type &&
                    symbol(operandStart, path: file, args: args) == original
            }) else { return false }

            // In an assignment SourceKit exposes the selected implicit append at the opening parenthesis.
            let name = operand.trimmingCharacters(in: CharacterSet(charactersIn: "`")) == "_swiftlintFormat"
                ? "_swiftlintFormat2" : "_swiftlintFormat"
            let setup = "({ () -> Swift.String in var " + name + ": Swift.String = \"\"; " + name + " = "
            guard let probe = modified(setup + literal + "; return " + name + " }())") else { return false }
            let position = start + setup.utf8.count + prefix.utf8.count
            let append = "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11Convertible"
            let expected = append + (type == "Swift.String" ? "Rzs20TextOutputStreamableRzlF" : "RzlF")
            return SourceKitEditorPreview.verify(probe, replacing: path, compilerArguments: args) { file, args in
                symbol(position, path: file, args: args) == expected
            }
        }
    }
}
