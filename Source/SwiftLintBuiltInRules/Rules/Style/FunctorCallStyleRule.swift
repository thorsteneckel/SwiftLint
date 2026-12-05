import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FunctorCallStyleRule: AnalyzerRule {
    var configuration = FunctorCallStyleConfiguration()

    static let description = RuleDescription(
        identifier: "functor_call_style",
        name: "Functor Call Style",
        description: "Use the configured spelling for a call to a callable value",
        rationale: """
            A nominal type can implement callAsFunction to support both a method call and function-call syntax.
            The compiler index identifies the selected method even for an implicit call. Before suggesting a
            different spelling, the analyzer verifies the receiver, argument types, result and method overload.
            Set prefer_explicit to true to require the method spelling. Closure values, method references and
            omitted or complex arguments are outside this check.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "struct F { func callAsFunction(_ x: Int) -> Int { x } }; func g(_ f: F) -> Int { f(1) }",
            "func use(_ f: (Int) -> Int) -> Int { f(1) }",
        ]),
        triggeringExamples: #examples([
            "struct F { func callAsFunction(_ x: Int) -> Int { x } }; func g(_ f: F) -> Int { f.↓callAsFunction(1) }",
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
        let candidates = visitor.calls.filter { $0.isExplicit != configuration.preferExplicit }
        guard candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let index = CallIndex(path: path, arguments: compilerArguments) else { return [] }
        let context = Context(file: file, path: path, arguments: compilerArguments, index: index,
                              types: SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments))
        return candidates.compactMap { call in
            guard call.matches(context) else { return nil }
            let spelling = configuration.preferExplicit ? "explicit callAsFunction" : "implicit call"
            let location = Location(file: file, position: call.marker.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Use the \(spelling) spelling for this callable value")
        }
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [Call]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let call = Call(node) {
                calls.append(call)
            }
        }
    }
}

private extension FunctorCallStyleRule {
    struct Method: Hashable {
        let name: String
        let usr: String
    }

    struct Context {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]
        let index: CallIndex
        let types: SourceKitExpressionTypes
    }

    struct Position: Hashable {
        let line: Int64
        let column: Int64
    }

    struct CallIndex {
        let methods: [Position: Set<Method>]

        init?(path: URL, arguments: [String]) {
            guard let raw = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
            else { return nil }
            let entries = SourceKittenDictionary(raw).traverseEntitiesDepthFirst { _, entity -> (Position, Method)? in
                guard entity.kind == "source.lang.swift.ref.function.method.instance",
                      let name = entity.name, name.hasPrefix("callAsFunction("), let usr = entity.symbolIdentifier,
                      let line = entity.line, let column = entity.column else { return nil }
                return (Position(line: line, column: column), Method(name: name, usr: usr))
            }
            methods = Dictionary(grouping: entries, by: \.0).mapValues { Set($0.map(\.1)) }
        }

        func method(at marker: TokenSyntax, converter: SourceLocationConverter) -> Method? {
            let location = converter.location(for: marker.positionAfterSkippingLeadingTrivia)
            return methods[Position(line: Int64(location.line), column: Int64(location.column))]?.onlyElement
        }
    }

    struct Call {
        let node: FunctionCallExprSyntax
        let base: DeclReferenceExprSyntax
        let opening: TokenSyntax
        let marker: TokenSyntax
        let isExplicit: Bool
        let arguments: LabeledExprListSyntax

        var receiver: TokenSyntax { base.baseName }

        init?(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let paren = node.leftParen, node.rightParen != nil,
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
                  node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }), node.arguments.allSatisfy({ argument in
                      let value = argument.expression
                      return value.is(DeclReferenceExprSyntax.self) || value.is(IntegerLiteralExprSyntax.self) ||
                          value.is(BooleanLiteralExprSyntax.self) ||
                          value.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
                  }) else { return nil }
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.text == "callAsFunction", member.declName.argumentNames == nil,
               let value = member.base?.as(DeclReferenceExprSyntax.self) {
                base = value
                marker = member.declName.baseName
                isExplicit = true
            } else if let value = node.calledExpression.as(DeclReferenceExprSyntax.self) {
                base = value
                marker = paren
                isExplicit = false
            } else {
                return nil
            }
            opening = paren
            self.node = node
            arguments = node.arguments
        }

        func matches(_ context: Context) -> Bool {
            let types = context.types
            guard let method = context.index.method(at: marker, converter: context.file.locationConverter),
                  method.name.count(where: { $0 == ":" }) == arguments.count,
                  let receiverUSR = receiver.functorUSR(in: context.path, arguments: context.arguments),
                  let result = types[node], let receiverType = types[base],
                  arguments.allSatisfy({ types[$0.expression] != nil }) else { return false }
            let start = base.endPositionBeforeTrailingTrivia.utf8Offset
            let end = node.calledExpression.endPositionBeforeTrailingTrivia.utf8Offset
            let original = Array(context.file.contents.utf8)
            guard !original[start..<end].contains(10), !original[start..<end].contains(13) else { return false }
            let replacement = isExplicit ? "" : ".callAsFunction"
            let delta = replacement.utf8.count - (end - start)
            var bytes = original
            bytes.replaceSubrange(start..<end, with: replacement.utf8)
            guard let revised = String(bytes: bytes, encoding: .utf8) else { return false }
            return verifyAlternate(revised, original: context.path, arguments: context.arguments) { updated, args in
                let alternatives = SourceKitExpressionTypes(file: updated, compilerArguments: args)
                let offset = isExplicit ? opening.positionAfterSkippingLeadingTrivia.utf8Offset + delta : start + 1
                let syntax = Parser.parse(source: revised)
                let converter = SourceLocationConverter(fileName: updated.path, tree: syntax)
                let updatedRange = node.functorRange.lowerBound..<(node.functorRange.upperBound + delta)
                guard let marker = syntax.token(at: AbsolutePosition(utf8Offset: offset)),
                      let indexed = CallIndex(path: updated, arguments: args),
                      indexed.method(at: marker, converter: converter) == method,
                      receiver.functorUSR(in: updated, arguments: args) == receiverUSR,
                      alternatives[base] == receiverType, alternatives[updatedRange] == result
                else { return false }
                return arguments.allSatisfy { argument in
                    let range = argument.expression.functorRange
                    let proposed = (range.lowerBound + delta)..<(range.upperBound + delta)
                    return alternatives[proposed] == types[argument.expression]
                }
            }
        }

        private func verifyAlternate(
            _ revised: String, original: URL, arguments: [String], check: (URL, [String]) -> Bool
        ) -> Bool {
            // SourceKit's semantic index reads a file from disk even when an editor buffer is open.
            let manager = FileManager.default
            let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
            } catch { return false }
            defer { try? manager.removeItem(at: directory) }
            let copy = directory.appendingPathComponent(original.lastPathComponent)
            guard manager.createFile(atPath: copy.path, contents: Data(revised.utf8),
                                     attributes: [.posixPermissions: 0o600]) else { return false }
            let inputs = arguments.map { $0 == original.filepath ? copy.filepath : $0 }
            return inputs.contains(copy.filepath) && copy.passesSourceKitTypeChecking(compilerArguments: inputs) &&
                check(copy, inputs)
        }
    }
}

private extension TokenSyntax {
    func functorUSR(in file: URL, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let raw = try? request.sendIfNotDisabled() else { return nil }
        let symbol = SourceKittenDictionary(raw)
        guard symbol.kind == "source.lang.swift.ref.var.local" else { return nil }
        return symbol.symbolIdentifier
    }
}

private extension SyntaxProtocol {
    var functorRange: Range<Int> {
        positionAfterSkippingLeadingTrivia.utf8Offset..<endPositionBeforeTrailingTrivia.utf8Offset
    }
}
