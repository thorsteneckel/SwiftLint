import SwiftLintCore
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SortedDictionaryLiteralKeysRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "sorted_dictionary_literal_keys",
        name: "Sorted Dictionary Literal Keys",
        description: "Order the string keys in each group of a constant lookup table alphabetically",
        rationale: """
            Sorting the written keys makes a constant lookup table easier to scan. Comments and blank lines separate
            independently sorted groups. Keys are compared case-insensitively as ASCII strings. The check requires
            distinct, static keys and scalar literal values to avoid suggesting that computations be reordered.
            The order of the source entries does not determine the iteration order of a Swift dictionary.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            #"let table = ["alpha": 1, "Beta": 2]"#,
            #"var table = ["Zulu": 1, "Alpha": 2]"#,
            #"let table = ["Zulu": value(), "Alpha": 2]"#,
            #"let table: Custom = ["Zulu": 1, "Alpha": 2]"#,
            #"let table = ["Zulu": 1, "Alpha": 2, "Zulu": 3]"#,
            #"consume(["Zulu": 1, "Alpha": 2])"#,
            #"let table = ["Zulu": 1, "Alpha": 2, "Beta": compute()]"#,
            #"struct Int {}; let table: [String: Int] = ["z": 1, "a": 2]"#,
            "let table = [\n    \"Zulu\": 1,\n\n    \"Alpha\": 2,\n]",
            "let table = [\n    \"Zulu\": 1, // old codes\n    \"Alpha\": 2,\n]",
        ]),
        triggeringExamples: #examples([
            #"let table = ["Zulu": 3, ↓"alpha": 1, "Beta": 2]"#,
            #"enum Config { static let names: [String: String] = ["z": "Z", ↓"a": "A"] }"#,
        ])
    )
}

private extension SortedDictionaryLiteralKeysRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: DictionaryExprSyntax) {
            guard case let .elements(elements) = node.content, elements.count > 1, node.isConstantLookupTable
            else { return }
            var seen = Set<String>()
            var previous: (key: String, trailing: Trivia)?
            var findings = [AbsolutePosition]()
            for element in elements {
                guard let spelling = element.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                      !spelling.isEmpty, spelling.utf8.allSatisfy({ (0x20...0x7E).contains($0) }),
                      seen.insert(spelling).inserted, element.value.isScalarLiteral else { return }
                let key = spelling.lowercased()
                if let previous, !(previous.trailing + element.leadingTrivia).separatesGroups, key < previous.key {
                    findings.append(element.key.positionAfterSkippingLeadingTrivia)
                }
                previous = (key, element.trailingTrivia)
            }
            violations.append(contentsOf: findings)
        }
    }
}

private extension DictionaryExprSyntax {
    var isConstantLookupTable: Bool {
        guard let binding = parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.pattern.is(IdentifierPatternSyntax.self), binding.accessorBlock == nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
              variable.bindingSpecifier.tokenKind == .keyword(.let) else { return false }
        guard let type = binding.typeAnnotation?.type else { return true }
        guard let dictionary = type.as(DictionaryTypeSyntax.self),
              dictionary.key.as(IdentifierTypeSyntax.self)?.name.text == "String",
              let value = dictionary.value.as(IdentifierTypeSyntax.self), value.genericArgumentClause == nil
        else { return false }
        let scalarTypes = [
            "String",
            "Bool",
            "Int",
            "Int8",
            "Int16",
            "Int32",
            "Int64",
            "UInt",
            "UInt8",
            "UInt16",
            "UInt32",
            "UInt64",
            "Float",
            "Double",
        ]
        guard scalarTypes.contains(value.name.text) else { return false }
        let names = ["String", value.name.text]
        return !root.tokens(viewMode: .sourceAccurate).contains { token in
            names.contains(token.text) && (token.parent?.asProtocol((any NamedDeclSyntax).self)?.name == token ||
                token.parent?.is(GenericParameterSyntax.self) == true)
        }
    }
}

private extension ExprSyntax {
    var isScalarLiteral: Bool {
        `is`(IntegerLiteralExprSyntax.self) || `is`(FloatLiteralExprSyntax.self) ||
            `is`(BooleanLiteralExprSyntax.self) || `as`(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
    }
}

private extension Trivia {
    var separatesGroups: Bool {
        if containsComments {
            return true
        }
        var newlines = 0
        for piece in self {
            switch piece {
            case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                newlines += count
            default: break
            }
        }
        return newlines > 1
    }
}
