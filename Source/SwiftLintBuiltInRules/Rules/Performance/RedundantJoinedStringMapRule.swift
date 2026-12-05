import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantJoinedStringMapRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_joined_string_map",
        name: "Redundant Joined String Map",
        description: "Join an array of strings directly when its map only converts each string to itself",
        rationale: """
            Converting existing Swift.String elements to String or reading their standard description leaves the
            elements unchanged. The analyzer resolves map, the conversion and joined, and checks the direct join
            in an in-memory editor. It accepts arrays, array slices and contiguous arrays of strings. A custom
            sequence can observe iteration before the separator is evaluated, so its eager mapping is preserved.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func text(_ chars: [Character]) -> String { chars.map { String($0) }.joined() }",
            "func text(_ words: [String]) -> String { words.map { $0.uppercased() }.joined() }",
        ]),
        triggeringExamples: #examples([
            "func text(_ words: [String]) -> String { words.↓map { String($0) }.joined() }",
            "func text(_ words: [String]) -> String { words.↓map(\\.description).joined(separator: \" \") }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.isRedundant(types: types, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.mapMember.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension RedundantJoinedStringMapRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "joined", let map = member.base?.as(FunctionCallExprSyntax.self),
                  let access = map.calledExpression.as(MemberAccessExprSyntax.self),
                  access.declName.baseName.text == "map", let base = access.base, let conversion = conversion(in: map)
            else { return }
            candidates.append(Candidate(join: node, joinedMember: member.declName.baseName, map: map,
                                        mapMember: access.declName.baseName, base: base, conversion: conversion))
        }

        private func conversion(in map: FunctionCallExprSyntax) -> Conversion? {
            guard map.additionalTrailingClosures.isEmpty else { return nil }
            if map.arguments.isEmpty, let closure = map.trailingClosure {
                return conversion(in: closure)
            }
            guard map.trailingClosure == nil, let argument = map.arguments.onlyElement?.expression else { return nil }
            if let closure = argument.as(ClosureExprSyntax.self) {
                return conversion(in: closure)
            }
            if let keyPath = argument.as(KeyPathExprSyntax.self),
               let property = keyPath.components.onlyElement?.component.as(KeyPathPropertyComponentSyntax.self),
               property.declName.baseName.text == "description" {
                return Conversion(token: property.declName.baseName, type: nil, input: nil)
            }
            return Conversion.initializer(argument)
        }

        private func conversion(in closure: ClosureExprSyntax) -> Conversion? {
            guard closure.signature?.capture == nil, closure.signature?.attributes.isEmpty != false,
                  closure.signature?.effectSpecifiers == nil, let item = closure.statements.onlyElement?.item,
                  let body = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression else { return nil }
            let name: String?
            switch closure.signature?.parameterClause {
            case let .simpleInput(list): name = list.onlyElement?.name.text
            case let .parameterClause(clause):
                name = clause.parameters.onlyElement.map { ($0.secondName ?? $0.firstName).text }
            case nil: name = "$0"
            @unknown default: return nil
            }
            guard let name else { return nil }
            if let property = body.as(MemberAccessExprSyntax.self), property.declName.baseName.text == "description",
               property.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name {
                return Conversion(token: property.declName.baseName, type: nil, input: property.base)
            }
            guard let call = body.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, [nil, "describing"].contains(argument.label?.text),
                  argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == name else { return nil }
            return Conversion.initializer(call.calledExpression, input: argument.expression)
        }
    }

    struct Candidate {
        let join: FunctionCallExprSyntax
        let joinedMember: TokenSyntax
        let map: FunctionCallExprSyntax
        let mapMember: TokenSyntax
        let base: ExprSyntax
        let conversion: Conversion

        private static let stringArrays = [
            "Swift.Array<Swift.String>",
            "Swift.ArraySlice<Swift.String>",
            "Swift.ContiguousArray<Swift.String>",
        ]

        func isRedundant(types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            if let input = conversion.input, types[input] != "Swift.String" {
                return false
            }
            guard let receiver = types[base], Self.stringArrays.contains(receiver),
                  types[map] == "Swift.Array<Swift.String>", types[join] == "Swift.String",
                  mapMember.refersToStandardLibrarySymbol(named: "map(_:)", in: path, compilerArguments: arguments),
                  joinedMember.refersToStandardLibrarySymbol(named: "joined(separator:)", in: path,
                                                             compilerArguments: arguments),
                  conversion.resolvesToString(in: path, arguments: arguments) else { return false }
            let range = base.endPositionBeforeTrailingTrivia.utf8Offset..<map.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= bytes.count else { return false }
            var preview = bytes
            preview.replaceSubrange(range, with: repeatElement(32, count: range.count))
            guard let source = String(bytes: preview, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let proposed = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return proposed[base] == receiver && proposed[join] == "Swift.String" &&
                    joinedMember.refersToStandardLibrarySymbol(
                        named: "joined(separator:)", in: file, compilerArguments: args
                    )
            }
        }
    }

    struct Conversion {
        let token: TokenSyntax
        let type: TokenSyntax?
        let input: ExprSyntax?

        static func initializer(_ expression: ExprSyntax, input: ExprSyntax? = nil) -> Self? {
            let callee: TokenSyntax?
            let base: ExprSyntax
            if let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "init" {
                let name = member.declName.baseName
                guard let receiver = member.base else { return Self(token: name, type: nil, input: input) }
                callee = name
                base = receiver
            } else {
                callee = nil
                base = expression
            }
            let type: TokenSyntax?
            if let qualified = base.as(MemberAccessExprSyntax.self),
               qualified.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
                type = qualified.declName.baseName
            } else {
                type = base.as(DeclReferenceExprSyntax.self)?.baseName
            }
            guard let type, type.text == "String" else { return nil }
            return Self(token: callee ?? type, type: type, input: input)
        }

        func resolvesToString(in path: URL, arguments: [String]) -> Bool {
            let cursor = { (token: TokenSyntax) -> [String: any SourceKitRepresentable]? in
                let offset = ByteCount(token.positionAfterSkippingLeadingTrivia)
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: offset, arguments: arguments
                )
                return try? request.sendIfNotDisabled()
            }
            guard let response = cursor(token) else { return false }
            if let type {
                let info = type == token ? response : cursor(type)
                guard info?["key.usr"] as? String == "s:SS" else { return false }
            }
            let others = response["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
            return ([response] + others).contains { symbol in
                guard symbol["key.is_system"]?.isEqualTo(true) == true, symbol["key.modulename"] as? String == "Swift",
                      let usr = symbol["key.usr"] as? String else { return false }
                if usr == "s:SS11descriptionSSvp" {
                    return true
                }
                guard usr.hasPrefix("s:SS"), let name = symbol["key.name"] as? String else { return false }
                return ["init(_:)", "init(describing:)"].contains(name)
            }
        }
    }
}
