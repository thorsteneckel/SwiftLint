import Foundation
import SwiftLintCore
import SwiftSyntax

struct PublicDefaultLiteralLengthRule: AnalyzerRule {
    var configuration = PublicDefaultLiteralLengthConfiguration()

    static let description = RuleDescription(
        identifier: "public_default_literal_length",
        name: "Public Default Literal Length",
        description: "Keep public function default literals within configured library interface limits",
        rationale: """
            Default arguments appear in the library interface consumed by client code. List the published
            modules in `library_modules` and set `maximum_source_bytes` or `maximum_source_characters`.
            Each positive limit counts the literal's Swift source spelling, including delimiters, escape
            sequences and numeric separators. Characters are extended grapheme clusters. Zero disables a limit.

            The analyzer checks explicit default arguments on compiler-visible public functions with public
            enclosing types, including members in extensions. It checks ordinary Swift strings and numbers.
            Inspect the emitted .swiftinterface for each release variant to include macro-generated declarations
            and toolchain-specific serialization. Review the API design before replacing a default expression.
            """,
        kind: .style,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard configuration.libraryModules.isNotEmpty,
              configuration.maximumSourceBytes > 0 || configuration.maximumSourceCharacters > 0,
              let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let candidates = visitor.candidates.compactMap { candidate -> (Candidate, String)? in
            guard let reason = excess(candidate.value.trimmedDescription) else { return nil }
            return (candidate, reason)
        }
        guard candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var symbols = [AbsolutePosition: ResolvedSymbolPath]()
        func resolve(_ token: TokenSyntax) -> ResolvedSymbolPath? {
            let position = token.positionAfterSkippingLeadingTrivia
            if let cached = symbols[position] {
                return cached
            }
            let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments)
            symbols[position] = symbol
            return symbol
        }
        return candidates.compactMap { candidate, reason in
            guard let function = resolve(candidate.function.name), function.isPublicAPI,
                  let module = function.components.first, configuration.libraryModules.contains(module),
                  candidate.isVisible(resolve: resolve),
                  candidate.isStandardLiteral(in: types, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.value.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private func excess(_ source: String) -> String? {
        let bytes = configuration.maximumSourceBytes
        if bytes > 0, source.utf8.count > bytes {
            return "Public default literal uses \(source.utf8.count) UTF-8 bytes (maximum \(bytes))"
        }
        let characters = configuration.maximumSourceCharacters
        if characters > 0, source.count > characters {
            return "Public default literal uses \(source.count) characters (maximum \(characters))"
        }
        return nil
    }
}

private extension PublicDefaultLiteralLengthRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError else { return }
            for parameter in node.signature.parameterClause.parameters {
                guard let value = parameter.defaultValue?.value else { continue }
                let prefix = value.as(PrefixOperatorExprSyntax.self)
                let literal = prefix?.expression ?? value
                if let string = literal.as(StringLiteralExprSyntax.self) {
                    guard prefix == nil, string.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) })
                    else { continue }
                } else {
                    guard literal.is(IntegerLiteralExprSyntax.self) || literal.is(FloatLiteralExprSyntax.self),
                          prefix.map({ $0.operator.text == "-" || $0.operator.text == "+" }) ?? true else { continue }
                }
                candidates.append(Candidate(function: node, value: value, literal: literal, sign: prefix?.operator))
            }
        }
    }

    struct Candidate {
        let function: FunctionDeclSyntax
        let value: ExprSyntax
        let literal: ExprSyntax
        let sign: TokenSyntax?

        func isStandardLiteral(in types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            if literal.is(StringLiteralExprSyntax.self) {
                return types[literal].map(Self.stringTypes.contains) == true
            }
            // Swift folds a negative numeric literal into a single typed expression with the sign included.
            if sign?.text == "-", types[literal] == nil {
                return types[value].map(Self.numericTypes.contains) == true
            }
            guard types[literal].map(Self.numericTypes.contains) == true else { return false }
            guard let sign else { return true }
            return sign.refersToStandardLibrarySymbol(named: sign.text + "(_:)", in: path, compilerArguments: arguments)
        }

        func isVisible(resolve: (TokenSyntax) -> ResolvedSymbolPath?) -> Bool {
            for owner in sequence(first: Syntax(function), next: \.parent).dropFirst() {
                if let ext = owner.as(ExtensionDeclSyntax.self) {
                    guard let tokens = Self.name(of: ext.extendedType), let last = tokens.last,
                          let symbol = resolve(last), symbol.components.count == tokens.count + 1,
                          tokens.allSatisfy({ resolve($0)?.isPublicAPI == true }) else { return false }
                } else if let named = owner.asProtocol((any NamedDeclSyntax).self),
                          resolve(named.name)?.isPublicAPI != true {
                    return false
                }
            }
            return true
        }

        private static func name(of type: TypeSyntax) -> [TokenSyntax]? {
            if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil {
                return [simple.name]
            }
            guard let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
                  let base = name(of: member.baseType) else { return nil }
            return base + [member.name]
        }

        private static let stringTypes: Set<String> = ["Swift.String", "Swift.StaticString", "Swift.Substring"]
        private static let numericTypes: Set<String> = [
            "Swift.Int",
            "Swift.UInt",
            "Swift.Int8",
            "Swift.UInt8",
            "Swift.Int16",
            "Swift.UInt16",
            "Swift.Int32",
            "Swift.UInt32",
            "Swift.Int64",
            "Swift.UInt64",
            "Swift.Int128",
            "Swift.UInt128",
            "Swift.Float16",
            "Swift.Float",
            "Swift.Double",
            "Swift.Float80",
        ]
    }
}
