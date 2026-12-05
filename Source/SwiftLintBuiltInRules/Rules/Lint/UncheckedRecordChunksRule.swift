import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct UncheckedRecordChunksRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unchecked_record_chunks",
        name: "Unchecked Record Chunks",
        description: "Validate the documented record width before returning a potentially short final chunk",
        rationale: """
            A fixed-width record API can return an incomplete record when it splits the input at regular intervals.
            Swift Algorithms chunks(ofCount:) deliberately retains the remainder, as does a bounded prefix of a slice.
            Require a production check only when the public API explicitly documents that the count must be a multiple
            of the same width. An ordinary chunking API may intentionally return a shorter last chunk.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            public func slices(_ bytes: [UInt8]) -> [ArraySlice<UInt8>] {
                stride(from: 0, to: bytes.count, by: 4).map { bytes.dropFirst($0).prefix(4) }
            }
            """,
            """
            /// - Precondition: bytes.count.isMultiple(of: 4).
            public func records(_ bytes: [UInt8]) -> [ArraySlice<UInt8>] {
                precondition(bytes.count.isMultiple(of: 4))
                return stride(from: 0, to: bytes.count, by: 4).map { bytes.dropFirst($0).prefix(4) }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            /// - Precondition: bytes.count.isMultiple(of: 4).
            public func records(_ bytes: [UInt8]) -> [ArraySlice<UInt8>] {
                return ↓stride(from: 0, to: bytes.count, by: 4).map { bytes.dropFirst($0).prefix(4) }
            }
            """,
            """
            /// - Precondition: bytes.count % 3 == 0.
            public func records(_ bytes: [Int]) -> [ArraySlice<Int>] {
                ↓assert(bytes.count.isMultiple(of: 3))
                return stride(from: 0, to: bytes.count, by: 3).map { bytes.dropFirst($0).prefix(3) }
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.functions.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.functions.compactMap { function in
            guard function.requiresValidation(types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let token = function.assertion ?? function.chunks.method
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var functions = [RecordFunction]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let function = RecordFunction(node) {
                functions.append(function)
            }
        }
    }
}

private struct RecordFunction {
    let name: TokenSyntax
    let chunks: RecordChunks
    let assertion: TokenSyntax?
    let checks: [(TokenSyntax, String)]

    init?(_ function: FunctionDeclSyntax) {
        guard function.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              function.modifiers.contains(keyword: .public), function.attributes.isEmpty,
              let parameter = function.signature.parameterClause.parameters.onlyElement, parameter.attributes.isEmpty,
              !parameter.type.is(AttributedTypeSyntax.self), let body = function.body?.statements,
              let last = body.last?.item,
              let expression = last.as(ReturnStmtSyntax.self)?.expression ?? last.as(ExprSyntax.self),
              let call = expression.as(FunctionCallExprSyntax.self), let chunks = RecordChunks(call),
              chunks.input.baseName.text == (parameter.secondName ?? parameter.firstName).text else { return nil }
        name = function.name
        self.chunks = chunks
        if body.count == 1 {
            assertion = nil
            checks = []
        } else {
            guard body.count == 2, let call = body.first?.item.as(FunctionCallExprSyntax.self),
                  let assertion = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  assertion.text == "assert",
                  let test = call.arguments.onlyElement?.expression.as(FunctionCallExprSyntax.self),
                  let arg = test.arguments.onlyElement, arg.label?.text == "of", arg.expression.integer == chunks.width,
                  let multiple = test.calledExpression.as(MemberAccessExprSyntax.self),
                  multiple.declName.baseName.text == "isMultiple",
                  let count = multiple.base?.as(MemberAccessExprSyntax.self), count.declName.baseName.text == "count",
                  count.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == chunks.input.baseName.text
            else { return nil }
            self.assertion = assertion
            checks = [
                (assertion, "assert(_:_:file:line:)"),
                (multiple.declName.baseName, "isMultiple(of:)"),
                (count.declName.baseName, "count"),
            ]
        }
    }

    // Collection.chunks(ofCount:) from the Algorithms module.
    private static let algorithmsChunksUSR = "s:Sl10AlgorithmsE6chunks7ofCountAA08ChunksOfD10CollectionVyxGSi_tF"

    func requiresValidation(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard let inputType = types[chunks.input], inputType.hasPrefix("Swift.Array<"),
              let info = name.symbol(path: path, arguments: arguments),
              let xml = info["key.doc.full_as_xml"] as? String else { return false }
        let count = chunks.input.baseName.text + ".count"
        let width = chunks.width
        let contracts = [
            "\(count).isMultiple(of: \(width))",
            "\(count).isMultiple(of:\(width))",
            "\(count) % \(width) == 0",
        ]
        guard DocCommentPreconditions.paragraphs(in: xml).contains(where: contracts.contains),
              (checks + chunks.standardSymbols).allSatisfy({ token, symbol in
                  token.refersToStandardLibrarySymbol(named: symbol, in: path, compilerArguments: arguments)
              }) else { return false }
        if chunks.standardSymbols.isEmpty {
            guard types[chunks.call] == "Algorithms.ChunksOfCountCollection<\(inputType)>",
                  let info = chunks.method.symbol(path: path, arguments: arguments),
                  info["key.modulename"]?.isEqualTo("Algorithms") == true,
                  info["key.usr"]?.isEqualTo(Self.algorithmsChunksUSR) == true else { return false }
            guard let wrapper = chunks.wrapper else { return true }
            guard let constructor = wrapper.symbol(path: path, arguments: arguments),
                  constructor["key.modulename"]?.isEqualTo("Swift") == true,
                  let selected = constructor["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
            else { return false }
            return selected.contains {
                $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true &&
                    $0["key.modulename"]?.isEqualTo("Swift") == true && $0["key.name"]?.isEqualTo("init(_:)") == true
            }
        }
        let element = inputType.dropFirst("Swift.Array<".count).dropLast()
        return types[chunks.call] == "Swift.Array<Swift.ArraySlice<\(element)>>"
    }
}

private struct RecordChunks {
    let call: FunctionCallExprSyntax
    let input: DeclReferenceExprSyntax
    let width: Int
    let method: TokenSyntax
    let standardSymbols: [(TokenSyntax, String)]
    let wrapper: TokenSyntax?

    init?(_ result: FunctionCallExprSyntax) {
        let call: FunctionCallExprSyntax
        if let constructor = result.calledExpression.lastToken(viewMode: .sourceAccurate), constructor.text == "Array",
           let arg = result.arguments.onlyElement, arg.label == nil, result.trailingClosure == nil,
           let nested = arg.expression.as(FunctionCallExprSyntax.self) {
            wrapper = constructor
            call = nested
        } else {
            wrapper = nil
            call = result
        }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
        self.call = call
        if member.declName.baseName.text == "chunks", let input = member.base?.as(DeclReferenceExprSyntax.self),
           let arg = call.arguments.onlyElement, arg.label?.text == "ofCount", let size = arg.expression.integer,
           size > 1, call.trailingClosure == nil {
            self.input = input
            width = size
            method = member.declName.baseName
            standardSymbols = []
            return
        }
        guard wrapper == nil, member.declName.baseName.text == "map", call.arguments.isEmpty,
              call.additionalTrailingClosures.isEmpty,
              let stride = member.base?.as(FunctionCallExprSyntax.self),
              let name = stride.calledExpression.lastToken(viewMode: .sourceAccurate),
              name.text == "stride", stride.arguments.map({ $0.label?.text }) == ["from", "to", "by"],
              stride.arguments.first?.expression.integer == 0,
              let end = stride.arguments.dropFirst().first?.expression.as(MemberAccessExprSyntax.self),
              end.declName.baseName.text == "count", let input = end.base?.as(DeclReferenceExprSyntax.self),
              let size = stride.arguments.last?.expression.integer, size > 1, let transform = call.trailingClosure,
              let slice = transform.boundedPrefix(input: input.baseName.text, width: size) else { return nil }
        self.input = input
        width = size
        method = name
        standardSymbols = [
            (name, "stride(from:to:by:)"),
            (end.declName.baseName, "count"),
            (member.declName.baseName, "map(_:)"),
            (slice.drop, "dropFirst(_:)"),
            (slice.prefix, "prefix(_:)"),
        ]
    }
}

private extension ClosureExprSyntax {
    func boundedPrefix(input: String, width: Int) -> (drop: TokenSyntax, prefix: TokenSyntax)? {
        let offset: String
        if let signature {
            guard signature.capture == nil, signature.attributes.isEmpty,
                  case let .simpleInput(parameters) = signature.parameterClause, let name = parameters.onlyElement?.name
            else { return nil }
            offset = name.text
        } else {
            offset = "$0"
        }
        guard let item = statements.onlyElement?.item,
              let expr = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self),
              let prefix = expr.as(FunctionCallExprSyntax.self),
              prefix.arguments.onlyElement?.expression.integer == width,
              let method = prefix.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "prefix",
              let drop = method.base?.as(FunctionCallExprSyntax.self),
              drop.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == offset,
              let base = drop.calledExpression.as(MemberAccessExprSyntax.self),
              base.declName.baseName.text == "dropFirst",
              base.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == input else { return nil }
        return (base.declName.baseName, method.declName.baseName)
    }
}

private extension ExprSyntax {
    var integer: Int? { `as`(IntegerLiteralExprSyntax.self).flatMap { Int($0.literal.text) } }
}

private extension TokenSyntax {
    func symbol(path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        return try? Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
            .sendIfNotDisabled()
    }
}
