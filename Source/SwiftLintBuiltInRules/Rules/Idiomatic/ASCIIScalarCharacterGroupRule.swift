import Foundation
import SwiftLintCore
import SwiftSyntax

struct ASCIIScalarCharacterGroupRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "ascii_scalar_character_group",
        name: "ASCII Scalar Character Group",
        description: "Use an equivalent ASCII scalar predicate for a known literal character group",
        rationale: """
            A protocol grammar can deliberately accept only ASCII digits, letters, hex digits or whitespace.
            Foundation's general-purpose letter and decimal digit sets include characters from other scripts.
            The analyzer checks the exact set of decoded scalars and the compiler-resolved membership operation
            before suggesting an ASCII predicate. Evaluate the original scalar expression once.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
                CharacterSet(charactersIn: ",;").contains(scalar)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func isDigit(_ scalar: Unicode.Scalar) -> Bool {
                CharacterSet(charactersIn: "0123456789").↓contains(scalar)
            }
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.members.compactMap { member in
            var seen = Set<Int>()
            guard let base = member.base,
                  let value = visitor.constants.value(of: base, in: path, arguments: compilerArguments, visited: &seen),
                  let call = value.as(FunctionCallExprSyntax.self),
                  let literal = FoundationCharacterSetLiteral(
                      call, path: path, arguments: compilerArguments, constants: visitor.constants
                  ),
                  let group = ASCIIMembership.groups[Set(literal.characters.unicodeScalars)],
                  let method = ResolvedSymbolPath(at: member.declName.baseName, in: path,
                                                  compilerArguments: compilerArguments, requiringSystem: true),
                  let module = method.components.first, ["Foundation", "FoundationEssentials"].contains(module),
                  method.components.dropFirst().elementsEqual(["CharacterSet", "contains(_:)"]) else { return nil }
            let position = member.declName.baseName.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: group.recommendation)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var members = [MemberAccessExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.trailingClosure == nil, let argument = node.arguments.onlyElement, argument.label == nil,
                  let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "contains" else { return }
            members.append(member)
        }
    }
}

enum ASCIIMembership: CaseIterable {
    case hexadecimal, decimal, letters, lowercase, uppercase, whitespace

    static let groups: [Set<Unicode.Scalar>: Self] = {
        let ascii = (UInt8(0)...127).map(Unicode.Scalar.init)
        var groups = [Set<Unicode.Scalar>: Self]()
        for group in allCases {
            groups[Set(ascii.filter(group.contains))] = group
        }
        return groups
    }()

    func contains(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.isASCII else { return false }
        switch self {
        case .hexadecimal: return scalar.properties.isASCIIHexDigit
        case .decimal: return (0x30...0x39).contains(scalar.value)
        case .letters: return scalar.properties.isAlphabetic
        case .lowercase: return scalar.properties.isLowercase
        case .uppercase: return scalar.properties.isUppercase
        case .whitespace: return scalar.properties.isWhitespace
        }
    }

    var recommendation: String {
        switch self {
        case .hexadecimal: "Check the scalar's properties.isASCIIHexDigit"
        case .decimal: "Check that the scalar value is in the ASCII digit range 0x30...0x39"
        case .letters: "Check that the scalar is ASCII and has the isAlphabetic property"
        case .lowercase: "Check that the scalar is ASCII and has the isLowercase property"
        case .uppercase: "Check that the scalar is ASCII and has the isUppercase property"
        case .whitespace: "Check that the scalar is ASCII and has the isWhitespace property"
        }
    }
}
