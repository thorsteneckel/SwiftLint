import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct CuckooConstantThenRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)
    static let description = RuleDescription(
        identifier: "cuckoo_constant_then",
        name: "Constant Cuckoo Then",
        description: "Review constant Cuckoo stub closures that can use thenReturn",
        kind: .idiomatic,
        nonTriggeringExamples: #examples(["stub.then { value in value + 1 }"]),
        triggeringExamples: [], requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty else { return [] }
        let visitor = CuckooConstantThenVisitor(viewMode: .sourceAccurate)
        guard let syntaxTree = file.foldedSyntaxTree else { return [] }
        visitor.walk(syntaxTree)
        return visitor.candidates.compactMap { candidate in
            guard let originalLiteral = Self.cursor(at: candidate.literalPosition, path: path,
                                                    arguments: compilerArguments),
                  (originalLiteral["key.usr"] as? String) == "s:Si",
                  let receiverType = Self.receiverType(candidate, path: path, arguments: compilerArguments),
                  Self.isConcreteIntStub(receiverType),
                  let receiverUSRs = Self.receiverUSRs(candidate, path: path, arguments: compilerArguments),
                  Self.isCuckooSymbol(at: candidate.start, path: path, arguments: compilerArguments,
                                      name: "then(_:)", trait: "StubFunctionThenTrait") else { return nil }
            var bytes = Array(file.contents.utf8)
            guard candidate.start <= candidate.end, candidate.end <= bytes.count else { return nil }
            let replacement = "thenReturn(\(candidate.integer) as Swift.Int)"
            bytes.replaceSubrange(candidate.start..<candidate.end, with: replacement.utf8)
            guard let rewritten = String(bytes: bytes, encoding: .utf8),
                  path.withSafelyTypeCheckedBuffer(contents: rewritten, compilerArguments: compilerArguments,
                                                   check: { virtual, arguments in
                        let typeOffset = candidate.start + "thenReturn(".utf8.count +
                            candidate.integer.utf8.count + " as Swift.".utf8.count
                        guard Self.receiverType(candidate, path: virtual, arguments: arguments) == receiverType,
                              Self.receiverUSRs(candidate, path: virtual, arguments: arguments) == receiverUSRs,
                              let typeInfo = try? Request.cursorInfoWithoutSymbolGraph(
                            file: virtual.filepath, offset: ByteCount(typeOffset), arguments: arguments
                        ).sendIfNotDisabled(), (typeInfo["key.usr"] as? String) == "s:Si" else { return false }
                        return Self.isCuckooSymbol(at: candidate.start, path: virtual, arguments: arguments,
                                                   name: "thenReturn(_:_:)",
                                                   trait: "StubFunctionThenReturnTrait")
                    }) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.start)))
        }
    }

    private static func cursor(
        at offset: Int, path: URL, arguments: [String]
    ) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        ).sendIfNotDisabled()
    }

    private static func receiverUSRs(
        _ candidate: CuckooConstantThenVisitor.Candidate,
        path: URL,
        arguments: [String]
    ) -> [String]? {
        let values = candidate.receiverTokens.compactMap { offset in
            cursor(at: offset, path: path, arguments: arguments)?["key.usr"] as? String
        }
        return values.count == candidate.receiverTokens.count && !values.isEmpty ? values : nil
    }

    private static func receiverType(
        _ candidate: CuckooConstantThenVisitor.Candidate,
        path: URL,
        arguments: [String]
    ) -> String? {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.rangeinfo"),
            "key.name": path.filepath,
            "key.sourcefile": path.filepath,
            "key.offset": Int64(candidate.receiverStart),
            "key.length": Int64(candidate.receiverEnd - candidate.receiverStart),
            "key.compilerargs": arguments,
        ])
        return (try? request.sendIfNotDisabled())?["key.typename"] as? String
    }

    static func isConcreteIntStub(_ type: String) -> Bool {
        guard let open = type.firstIndex(of: "<"), type.last == ">" else { return false }
        let base = String(type[..<open]).split(separator: ".").last.map(String.init)
        guard base == "ProtocolStubFunction" || base == "ClassStubFunction" else { return false }
        let inner = type[type.index(after: open)..<type.index(before: type.endIndex)]
        guard let separator = topLevelSeparator(in: inner) else { return false }
        let output = inner[inner.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return output == "Int" || output == "Swift.Int"
    }

    private static func topLevelSeparator(in inner: Substring) -> String.Index? {
        var depth = 0
        var separator: String.Index?
        for index in inner.indices {
            switch inner[index] {
            case "<", "(", "[": depth += 1
            case ">":
                if index == inner.startIndex || inner[inner.index(before: index)] != "-" {
                    depth -= 1
                }
            case ")", "]": depth -= 1
            case "," where depth == 0:
                guard separator == nil else { return nil }
                separator = index
            default: break
            }
            if depth < 0 {
                return nil
            }
        }
        guard depth == 0 else { return nil }
        return separator
    }

    private static func isCuckooSymbol(
        at offset: Int,
        path: URL,
        arguments: [String],
        name: String,
        trait: String
    ) -> Bool {
        guard let response = cursor(at: offset, path: path, arguments: arguments),
              let usr = response["key.usr"] as? String, usr.hasPrefix("s:6Cuckoo"),
              usr.contains("\(trait.utf8.count)\(trait)"),
              (response["key.modulename"] as? String) == "Cuckoo",
              (response["key.name"] as? String) == name else { return false }
        return true
    }
}

final class CuckooConstantThenVisitor: SyntaxVisitor {
    struct Candidate {
        let start: Int
        let end: Int
        let integer: String
        let literalPosition: Int
        let receiverStart: Int
        let receiverEnd: Int
        let receiverTokens: [Int]
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard node.arguments.isEmpty, node.additionalTrailingClosures.isEmpty,
              let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "then", let receiver = member.base,
              receiverHasNoUnverifiedOperations(receiver),
              let closure = node.trailingClosure, closure.statements.count == 1,
              closure.signature?.capture == nil, closure.signature?.effectSpecifiers == nil,
              closure.signature?.returnClause == nil,
              closure.signature?.attributes.isEmpty != false,
              let statement = closure.statements.first?.item,
              let expression = statement.as(ReturnStmtSyntax.self)?.expression ?? statement.as(ExprSyntax.self),
              let integer = expression.as(IntegerLiteralExprSyntax.self) else { return }
        candidates.append(Candidate(start: member.declName.baseName.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    end: node.endPositionBeforeTrailingTrivia.utf8Offset,
                                    integer: integer.trimmedDescription,
                                    literalPosition: integer.literal.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    receiverStart: receiver.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    receiverEnd: receiver.endPositionBeforeTrailingTrivia.utf8Offset,
                                    receiverTokens: receiver.tokens(viewMode: .sourceAccurate).compactMap { token in
                                        guard case .identifier = token.tokenKind else { return nil }
                                        return token.positionAfterSkippingLeadingTrivia.utf8Offset
                                    }))
    }

    private func receiverHasNoUnverifiedOperations(_ receiver: ExprSyntax) -> Bool {
        let visitor = CuckooReceiverSafetyVisitor(viewMode: .sourceAccurate)
        visitor.walk(receiver)
        return visitor.isSafe
    }
}

private final class CuckooReceiverSafetyVisitor: SyntaxVisitor {
    private(set) var isSafe = true

    override func visit(_: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: PrefixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: PostfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: SubscriptCallExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: IntegerLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: FloatLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: BooleanLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: NilLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }

    override func visit(_: OptionalChainingExprSyntax) -> SyntaxVisitorContinueKind {
        isSafe = false
        return .skipChildren
    }
}
