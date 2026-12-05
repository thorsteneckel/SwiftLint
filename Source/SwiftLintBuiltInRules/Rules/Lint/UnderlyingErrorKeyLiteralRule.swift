import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct UnderlyingErrorKeyLiteralRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "underlying_error_key_literal",
        name: "Underlying Error Key Literal",
        description: "Use Foundation.NSUnderlyingErrorKey to expose the caught error as the underlying cause",
        rationale: """
            Foundation looks up the value of its NSUnderlyingErrorKey constant. A string containing the constant's
            name is a different dictionary key, so the resulting NSError does not expose the cause through that key.
            This analyzer checks a caught error explicitly attached to a newly thrown NSError. It leaves intentionally
            omitted causes and existing underlying-error entries alone and verifies the replacement in the target SDK.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func work() throws {}
            public func load() throws {
                do { try work() } catch {
                    throw NSError(domain: "Store", code: 1, userInfo: [NSUnderlyingErrorKey: error])
                }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func work() throws {}
            public func load() throws {
                do { try work() } catch {
                    throw NSError(domain: "Store", code: 1, userInfo: [↓"NSUnderlyingErrorKey": error])
                }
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
        let finder = Visitor(viewMode: .sourceAccurate)
        guard let tree = file.foldedSyntaxTree else { return [] }
        finder.walk(tree)
        guard finder.entries.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.entries.compactMap { entry in
            guard entry.isUnderlyingCause(types: types, path: path, arguments: compilerArguments),
                  entry.resolvesKey(bytes, path: path, arguments: compilerArguments) else { return nil }
            let position = entry.literal.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var entries = [UnderlyingCause]()

        override func visitPost(_ node: CatchClauseSyntax) {
            if let cause = UnderlyingCause(node) {
                entries.append(cause)
            }
        }
    }
}

private struct UnderlyingCause {
    let literal: StringLiteralExprSyntax
    let value: TokenSyntax
    let definition: Int
    let constructor: FunctionCallExprSyntax
    let label: TokenSyntax
    let otherKeys: [TokenSyntax]
    let bridge: TokenSyntax?

    init?(_ clause: CatchClauseSyntax) {
        guard let statement = clause.body.statements.onlyElement?.item.as(ThrowStmtSyntax.self),
              let call = statement.expression.as(FunctionCallExprSyntax.self), call.arguments.count == 3,
              let info = call.arguments.last, let label = info.label, label.text == "userInfo",
              let dictionary = info.expression.as(DictionaryExprSyntax.self),
              let entries = dictionary.content.as(DictionaryElementListSyntax.self)?.underlyingCauseEntry,
              let string = entries.element.key.as(StringLiteralExprSyntax.self) else { return nil }
        let matched = entries.element
        let reference: ExprSyntax
        if let cast = matched.value.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil {
            guard let target = cast.type.lastToken(viewMode: .sourceAccurate), target.text == "NSError"
            else { return nil }
            bridge = target
            reference = cast.expression
        } else {
            bridge = nil
            reference = matched.value
        }
        guard let reference = reference.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
        if clause.catchItems.isEmpty, reference.text == "error" {
            definition = clause.body.leftBrace.positionAfterSkippingLeadingTrivia.utf8Offset
        } else {
            guard let item = clause.catchItems.onlyElement,
                  let binding = item.pattern?.as(ValueBindingPatternSyntax.self),
                  binding.bindingSpecifier.text == "let",
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  name.text == reference.text else { return nil }
            definition = name.positionAfterSkippingLeadingTrivia.utf8Offset
        }
        self.label = label
        literal = string
        value = reference
        constructor = call
        otherKeys = entries.others
    }

    func isUnderlyingCause(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard NSUnderlyingErrorKey != "NSUnderlyingErrorKey", types[constructor] == "Foundation.NSError",
              label.isFoundationError("init(domain:code:userInfo:)", at: path, arguments: arguments),
              bridge?.isFoundationError("NSError", at: path, arguments: arguments) != false,
              otherKeys.allSatisfy({ $0.isFoundationError($0.text, at: path, arguments: arguments) })
        else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(value.positionAfterSkippingLeadingTrivia.utf8Offset),
            arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              path.matchesSourceKitFilePath(info["key.filepath"] as? String), let offset = info["key.offset"] as? Int64
        else { return false }
        return Int(offset) == definition
    }

    func resolvesKey(_ original: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = literal.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = literal.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= original.count else { return false }
        var bytes = original
        bytes.replaceSubrange(start..<end, with: "Foundation.NSUnderlyingErrorKey".utf8)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let offset = start + "Foundation.".utf8.count
            let key = TokenSyntax.identifier("NSUnderlyingErrorKey").with(\.leadingTrivia, .spaces(offset))
            return key.isFoundationError("NSUnderlyingErrorKey", at: virtual, arguments: inputs)
        }
    }
}

private extension DictionaryElementListSyntax {
    var underlyingCauseEntry: (element: DictionaryElementSyntax, others: [TokenSyntax])? {
        var matched: DictionaryElementSyntax?
        var others = [TokenSyntax]()
        let reserved = [NSUnderlyingErrorKey, "NSMultipleUnderlyingErrors", "NSMultipleUnderlyingErrorsKey"]
        let captions = [
            "NSLocalizedDescriptionKey",
            "NSLocalizedFailureReasonErrorKey",
            "NSLocalizedRecoverySuggestionErrorKey",
        ]
        for element in self {
            if let string = element.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                if string == "NSUnderlyingErrorKey" {
                    guard matched == nil else { return nil }
                    matched = element
                } else if reserved.contains(string) {
                    return nil
                }
            } else {
                let name: TokenSyntax?
                if let ref = element.key.as(DeclReferenceExprSyntax.self) {
                    name = ref.baseName
                } else if let member = element.key.as(MemberAccessExprSyntax.self),
                          member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Foundation" {
                    name = member.declName.baseName
                } else {
                    return nil
                }
                guard let name, captions.contains(name.text) else { return nil }
                others.append(name)
            }
        }
        return matched.map { ($0, others) }
    }
}

private extension TokenSyntax {
    func isFoundationError(_ name: String, at path: URL, arguments: [String]) -> Bool {
        refersToSystemSymbol(named: name, inModules: ["Foundation", "Foundation.NSError"], in: path,
                             compilerArguments: arguments)
    }
}
