import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantSyntaxNodeConversionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_syntax_node_conversion",
        name: "Redundant Syntax Node Conversion",
        description: "Use the concrete syntax node directly after an identity-preserving type erasure",
        rationale: """
            In a visitor taking `FunctionDeclSyntax`, `Syntax(node).as(FunctionDeclSyntax.self)` recovers
            the node already in hand. The same applies to `DeclSyntax(node)` and the node's underlying
            `_syntaxNode`. Use the original node when a concrete value is required. Preserve the optional
            result explicitly if the consumer distinguishes an optional from its wrapped value.

            A cast from a general child to a specific syntax kind tests new information. Swift and
            SwiftSyntax already diagnose a direct conditional cast to its own type on current toolchains.
            """,
        kind: .idiomatic,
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
        guard visitor.conversions.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.conversions.compactMap { conversion in
            guard let reason = conversion.reason(in: path, arguments: compilerArguments, types: types)
            else { return nil }
            let location = Location(file: file, position: conversion.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private enum Erasure {
        case initializer(TokenSyntax)
        case property(TokenSyntax)
    }

    private struct Conversion {
        private static let wrappers = [
            "Syntax",
            "DeclSyntax",
            "ExprSyntax",
            "PatternSyntax",
            "StmtSyntax",
            "TypeSyntax",
        ]

        let call: FunctionCallExprSyntax
        let method: TokenSyntax
        let target: TokenSyntax
        let original: DeclReferenceExprSyntax
        let erasure: Erasure

        init?(_ call: FunctionCallExprSyntax) {
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  ["as", "cast"].contains(member.declName.baseName.text),
                  let argument = call.arguments.onlyElement, argument.label == nil,
                  let metatype = argument.expression.as(MemberAccessExprSyntax.self),
                  metatype.declName.baseName.tokenKind == .keyword(.self),
                  let target = metatype.base?.as(DeclReferenceExprSyntax.self)?.baseName ??
                    metatype.base?.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  let base = member.base else { return nil }
            if let wrapper = base.as(FunctionCallExprSyntax.self), let wrapped = wrapper.arguments.onlyElement,
               wrapped.label == nil, wrapper.trailingClosure == nil,
               let original = wrapped.expression.as(DeclReferenceExprSyntax.self),
               let initializer = wrapper.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                wrapper.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName {
                erasure = .initializer(initializer)
                self.original = original
            } else if let access = base.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "_syntaxNode",
                      let original = access.base?.as(DeclReferenceExprSyntax.self) {
                erasure = .property(access.declName.baseName)
                self.original = original
            } else {
                return nil
            }
            self.call = call
            self.method = member.declName.baseName
            self.target = target
        }

        func reason(in path: URL, arguments: [String], types: SourceKitExpressionTypes) -> String? {
            guard let type = ResolvedSymbolPath(at: target, in: path, compilerArguments: arguments),
                  type.components.count == 2, type.components.first == "SwiftSyntax",
                  let name = type.components.last, !Self.wrappers.contains(name),
                  let concrete = types[original], concrete == type.components.joined(separator: "."),
                  let selected = ResolvedSymbolPath(at: method, in: path, compilerArguments: arguments),
                  selected.components.first == "SwiftSyntax", selected.components.last == method.text + "(_:)",
                  types[call] == (method.text == "as" ? "Swift.Optional<" + concrete + ">" : concrete),
                  preservesNode(in: path, arguments: arguments) else { return nil }
            let binding = original.baseName.text
            if method.text == "as" {
                return "`\(binding)` has the concrete type. Use `Optional.some(\(binding))` if an optional is needed"
            }
            return "Use `\(binding)` directly. The SwiftSyntax conversion returns the same node"
        }

        private func preservesNode(in path: URL, arguments: [String]) -> Bool {
            switch erasure {
            case let .property(token):
                let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
                return symbol?.components.first == "SwiftSyntax" && symbol?.components.last == "_syntaxNode"
            case let .initializer(token):
                let offset = ByteCount(token.positionAfterSkippingLeadingTrivia)
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: offset, arguments: arguments
                )
                guard let info = try? request.sendIfNotDisabled(), info["key.modulename"] as? String == "SwiftSyntax",
                      let name = info["key.name"] as? String,
                      Self.wrappers.contains(name),
                      let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] else {
                    return false
                }
                let constructors = secondary.filter {
                    $0["key.kind"] as? String == "source.lang.swift.ref.function.constructor"
                }
                guard let constructor = constructors.onlyElement,
                      constructor["key.modulename"] as? String == "SwiftSyntax",
                      constructor["key.name"] as? String == "init(_:)",
                      let declaration = constructor["key.annotated_decl"] as? String else { return false }
                return declaration.contains("some <Type ") &&
                    declaration.hasSuffix(">\(name)Protocol</Type>)</Declaration>")
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var conversions = [Conversion]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let conversion = Conversion(node) {
                conversions.append(conversion)
            }
        }
    }
}
