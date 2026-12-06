import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct UnderlyingErrorKeyLiteralRule: AnalyzerRule {
    var configuration = UnderlyingErrorKeyLiteralConfiguration()

    static let description = RuleDescription(
        identifier: "underlying_error_key_literal",
        name: "Underlying Error Key Literal",
        description: "Use Foundation.NSUnderlyingErrorKey to expose the caught error as the underlying cause",
        rationale: """
            Foundation looks up the value of its NSUnderlyingErrorKey constant. A string containing the constant's
            name is a different dictionary key, so the resulting NSError does not expose the cause through that key.
            This analyzer checks a caught error explicitly attached to a newly thrown NSError. It leaves intentionally
            omitted causes and existing underlying-error entries alone and verifies the replacement in the target SDK.
            Projects can additionally configure `cause_preserving_function_usrs` with SourceKit `key.usr` values
            of functions that must preserve causes. Obtain a USR from SourceKit cursor information at the function
            declaration, for example `s:3App4loadyyKF` for a matching function in module `App`. In those
            functions, a direct catch-to-throw translation to a
            Foundation NSError with missing, nil, empty, or clearly cause-free userInfo is reported. The default
            empty list disables this additional check. Only literal strings under Foundation localized-description,
            failure-reason, and recovery-suggestion keys are recognized as cause-free dictionary entries. Unknown
            keys and values, nested closures, custom NSError
            types and rethrows are left alone; this check does not infer a privacy policy or offer a correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func work() throws {}
            func boundary() throws {
                do { try work() } catch { throw NSError(domain: "Store", code: 1) }
            }
            """,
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
        let finder = Visitor(collectOmissions: !configuration.causePreservingFunctionUSRs.isEmpty)
        guard let tree = file.foldedSyntaxTree else { return [] }
        finder.walk(tree)
        guard finder.entries.isNotEmpty || finder.omissions.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        let literalViolations: [StyleViolation] = finder.entries.compactMap { entry in
            guard entry.isUnderlyingCause(types: types, path: path, arguments: compilerArguments),
                  entry.resolvesKey(bytes, path: path, arguments: compilerArguments) else { return nil }
            let position = entry.literal.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
        let omissionViolations: [StyleViolation] = finder.omissions.compactMap { omission in
            guard omission.isSelected(configuration.causePreservingFunctionUSRs, path: path,
                                      arguments: compilerArguments),
                  omission.isFoundationNSError(types: types, path: path, arguments: compilerArguments) else {
                return nil
            }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file,
                                                     position: omission.constructor.positionAfterSkippingLeadingTrivia),
                                  reason: "Preserve the caught error as the underlying cause at this boundary")
        }
        return literalViolations + omissionViolations
    }

    private final class Visitor: SyntaxVisitor {
        var entries = [UnderlyingCause]()
        var omissions = [MissingUnderlyingCause]()
        private let collectOmissions: Bool

        init(collectOmissions: Bool) {
            self.collectOmissions = collectOmissions
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: CatchClauseSyntax) {
            if let cause = UnderlyingCause(node) {
                entries.append(cause)
            }
            if collectOmissions, let omission = MissingUnderlyingCause(node) {
                omissions.append(omission)
            }
        }
    }
}

private struct MissingUnderlyingCause {
    let constructor: FunctionCallExprSyntax
    let functionName: TokenSyntax
    let initializerLabel: TokenSyntax
    let captionKeys: [TokenSyntax]

    init?(_ clause: CatchClauseSyntax) {
        guard let statement = clause.body.statements.onlyElement?.item.as(ThrowStmtSyntax.self),
              let call = statement.expression.as(FunctionCallExprSyntax.self),
              (2...3).contains(call.arguments.count),
              let label = call.arguments.last?.label else { return nil }
        var ancestor = Syntax(clause).parent
        var function: FunctionDeclSyntax?
        while let node = ancestor {
            if node.is(ClosureExprSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(AccessorDeclSyntax.self) {
                return nil
            }
            if let declaration = node.as(FunctionDeclSyntax.self) {
                function = declaration
                break
            }
            ancestor = node.parent
        }
        guard let function else { return nil }
        guard let captions = Self.causeFreeCaptionKeys(call, label: label) else { return nil }
        constructor = call
        functionName = function.name
        initializerLabel = label
        captionKeys = captions
    }

    private static func causeFreeCaptionKeys(_ call: FunctionCallExprSyntax, label: TokenSyntax) -> [TokenSyntax]? {
        guard call.arguments.count == 3 else { return label.text == "code" ? [] : nil }
        guard label.text == "userInfo", let argument = call.arguments.last else { return nil }
        guard !argument.expression.is(NilLiteralExprSyntax.self) else { return [] }
        guard let dictionary = argument.expression.as(DictionaryExprSyntax.self) else { return nil }
        guard let elements = dictionary.content.as(DictionaryElementListSyntax.self) else { return [] }
        let allowed = [
            "NSLocalizedDescriptionKey",
            "NSLocalizedFailureReasonErrorKey",
            "NSLocalizedRecoverySuggestionErrorKey",
        ]
        var captions = [TokenSyntax]()
        for entry in elements {
            guard entry.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil else { return nil }
            let key = entry.key.as(DeclReferenceExprSyntax.self)?.baseName ??
                entry.key.as(MemberAccessExprSyntax.self).flatMap { member in
                    member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Foundation" ?
                        member.declName.baseName : nil
                }
            guard let key, allowed.contains(key.text) else { return nil }
            captions.append(key)
        }
        return captions
    }

    func isSelected(_ usrs: Set<String>, path: URL, arguments: [String]) -> Bool {
        guard !usrs.isEmpty else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(functionName.positionAfterSkippingLeadingTrivia.utf8Offset),
            arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let usr = info["key.usr"] as? String else { return false }
        return usrs.contains(usr)
    }

    func isFoundationNSError(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        types[constructor] == "Foundation.NSError" &&
            initializerLabel.isFoundationError("init(domain:code:userInfo:)", at: path, arguments: arguments) &&
            captionKeys.allSatisfy { $0.isFoundationError($0.text, at: path, arguments: arguments) }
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
