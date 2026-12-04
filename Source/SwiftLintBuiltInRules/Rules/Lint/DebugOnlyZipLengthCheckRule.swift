import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DebugOnlyZipLengthCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "debug_only_zip_length_check",
        name: "Debug-Only Zip Length Check",
        description: "Use a production check for the documented equal-length requirement before zipping these arrays",
        rationale: """
            Swift's zip stops at the shorter input. A debug assertion cannot validate a documented equal-length
            precondition in a normal optimized build. Use precondition or validate the input and report an error.
            This analyzer checks public functions whose two array parameters are compared in a DocC Precondition,
            checked with assert and then returned as a zip sequence, an array of pairs or a dictionary.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            /// - Precondition: `keys.count == values.count`.
            public func pair(_ keys: [Int], _ values: [String]) -> [(Int, String)] {
                precondition(keys.count == values.count)
                return Array(zip(keys, values))
            }
            """,
            "public func pair(_ a: [Int], _ b: [String]) -> [(Int, String)] { Array(zip(a, b)) }",
        ]),
        triggeringExamples: #examples([
            """
            /// - Precondition: `keys.count == values.count`.
            public func pair(_ keys: [Int], _ values: [String]) -> [(Int, String)] {
                ↓assert(keys.count == values.count)
                return Array(zip(keys, values))
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.functions.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.functions.compactMap { function in
            guard function.requiresEqualLengths(types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let position = function.assertion.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var functions = [PairingFunction]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let candidate = PairingFunction(node) { functions.append(candidate) }
        }
    }
}

private struct PairingFunction {
    let name: TokenSyntax
    let assertion: TokenSyntax
    let left: MemberAccessExprSyntax
    let right: MemberAccessExprSyntax
    let equality: TokenSyntax
    let zip: TokenSyntax
    let output: (type: TokenSyntax, initializer: String)?

    init?(_ function: FunctionDeclSyntax) {
        let parameters = function.signature.parameterClause.parameters
        guard function.modifiers.contains(keyword: .public),
              function.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              parameters.count == 2, let body = function.body?.statements, body.count == 2,
              let check = body.first?.item.as(FunctionCallExprSyntax.self),
              let assertion = check.calledExpression.lastToken(viewMode: .sourceAccurate), assertion.text == "assert",
              let condition = check.arguments.first?.expression.as(InfixOperatorExprSyntax.self),
              let left = condition.leftOperand.as(MemberAccessExprSyntax.self), left.declName.baseName.text == "count",
              let right = condition.rightOperand.as(MemberAccessExprSyntax.self),
              right.declName.baseName.text == "count",
              let lhs = left.base?.as(DeclReferenceExprSyntax.self)?.baseName.text,
              let rhs = right.base?.as(DeclReferenceExprSyntax.self)?.baseName.text, lhs != rhs,
              Set(parameters.map { ($0.secondName ?? $0.firstName).text }) == Set([lhs, rhs]),
              let comparison = condition.operator.as(BinaryOperatorExprSyntax.self)?.operator, comparison.text == "==",
              let result = body.last?.item.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self),
              let pair = PairingResult(result, inputs: [lhs, rhs]) else { return nil }
        name = function.name
        self.assertion = assertion
        self.left = left
        self.right = right
        equality = comparison
        zip = pair.zip
        output = pair.output
    }

    func requiresEqualLengths(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard let lhs = left.base, let rhs = right.base,
              types[lhs]?.hasPrefix("Swift.Array<") == true, types[rhs]?.hasPrefix("Swift.Array<") == true,
              [left.declName.baseName, right.declName.baseName].allSatisfy({
                  $0.refersToStandardLibrarySymbol(named: "count", in: path, compilerArguments: arguments)
              }),
              equality.refersToStandardLibrarySymbol(named: "==(_:_:)", in: path, compilerArguments: arguments),
              assertion.refersToStandardLibrarySymbol(named: "assert(_:_:file:line:)", in: path,
                                                      compilerArguments: arguments),
              zip.refersToStandardLibrarySymbol(named: "zip(_:_:)", in: path, compilerArguments: arguments),
              let xml = name.symbol(in: path, arguments: arguments)?["key.doc.full_as_xml"] as? String,
              EqualLengthContract.matches(xml, names: [lhs.trimmedDescription, rhs.trimmedDescription])
        else { return false }
        guard let output else { return true }
        let info = output.type.symbol(in: path, arguments: arguments)
        guard info?["key.is_system"]?.isEqualTo(true) == true, info?["key.modulename"]?.isEqualTo("Swift") == true,
              let selected = info?["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
        else { return false }
        return selected.contains {
            $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true &&
                $0["key.modulename"]?.isEqualTo("Swift") == true &&
                $0["key.name"]?.isEqualTo(output.initializer) == true
        }
    }
}

private struct PairingResult {
    let zip: TokenSyntax
    let output: (type: TokenSyntax, initializer: String)?

    init?(_ result: FunctionCallExprSyntax, inputs: Set<String>) {
        guard let name = result.calledExpression.lastToken(viewMode: .sourceAccurate), result.trailingClosure == nil
        else { return nil }
        let zipped: FunctionCallExprSyntax
        if name.text == "zip" {
            output = nil
            zipped = result
        } else {
            guard let argument = result.arguments.onlyElement,
                  let call = argument.expression.as(FunctionCallExprSyntax.self)
            else { return nil }
            switch (name.text, argument.label?.text) {
            case ("Array", nil): output = (name, "init(_:)")
            case ("Dictionary", "uniqueKeysWithValues"): output = (name, "init(uniqueKeysWithValues:)")
            default: return nil
            }
            zipped = call
        }
        let names = zipped.arguments.compactMap { $0.expression.as(DeclReferenceExprSyntax.self)?.baseName.text }
        guard let zip = zipped.calledExpression.lastToken(viewMode: .sourceAccurate), zip.text == "zip",
              zipped.arguments.count == 2, zipped.arguments.allSatisfy({ $0.label == nil }),
              Set(names) == inputs
        else { return nil }
        self.zip = zip
    }
}

private final class EqualLengthContract: NSObject, XMLParserDelegate {
    private var elements = [String]()
    private var paragraph: String?
    private var found = false
    private let operands: Set<String>

    private init(names: Set<String>) { operands = Set(names.map { $0 + ".count" }) }

    static func matches(_ xml: String, names: Set<String>) -> Bool {
        let delegate = EqualLengthContract(names: names)
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        return parser.parse() && delegate.found
    }

    func parser(
        _: XMLParser,
        didStartElement name: String,
        namespaceURI _: String?,
        qualifiedName _: String?,
        attributes _: [String: String]
    ) {
        elements.append(name)
        if elements.suffix(4) == ["CommentParts", "Discussion", "Precondition", "Para"] {
            paragraph = ""
        } else if name != "codeVoice" {
            paragraph = nil
        }
    }

    func parser(_: XMLParser, foundCharacters characters: String) { paragraph?.append(characters) }

    func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
        if name == "Para", var text = paragraph {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.last == "." { text.removeLast() }
            let parts = text.components(separatedBy: "==").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            found = found || (parts.count == 2 && Set(parts) == operands)
            paragraph = nil
        }
        elements.removeLast()
    }
}

private extension TokenSyntax {
    func symbol(in path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset), arguments: arguments
        ).sendIfNotDisabled()
    }
}
