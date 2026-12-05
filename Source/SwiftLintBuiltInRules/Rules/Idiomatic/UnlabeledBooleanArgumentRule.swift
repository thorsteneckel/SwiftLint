import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct UnlabeledBooleanArgumentRule: AnalyzerRule {
    var configuration = UnlabeledBooleanArgumentConfiguration()

    static let description = RuleDescription(
        identifier: "unlabeled_boolean_argument",
        name: "Unlabeled Boolean Argument",
        description: "Use a descriptive argument label or enum for an unexplained positional Boolean literal",
        rationale: """
            At present(item, true) the reader needs the declaration to understand the mode. An external
            label such as animated makes the call readable. For distinct modes, consider a named enum.
            Check calls to functions declared in the compiler's input files. Single-argument setters,
            explicitly named flags, and names in allowed_functions are exempt. Overrides and protocol
            requirements keep their prescribed signatures.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func setEnabled(_ value: Bool) {}; setEnabled(true)",
            "func show(animated: Bool) {}; show(animated: false)",
        ]),
        triggeringExamples: #examples([
            "func show(_ animated: Bool = false) {}; show(↓true)",
            "func update(_ name: String, _ clear: Bool) {}; update(\"a\", ↓false)",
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
        let inputs = Set(compilerArguments.filter { $0.hasSuffix(".swift") })
        var files = [path.filepath: file]
        return visitor.calls.flatMap { call -> [StyleViolation] in
            guard let token = call.callee, !configuration.allowedFunctions.contains(token.text),
                  let symbol = Self.symbol(token, path, compilerArguments),
                  symbol.value["key.overrides"] == nil,
                  let source = symbol.value["key.filepath"] as? String,
                  let offset = symbol.value["key.offset"] as? Int64,
                  path.matchesSourceKitFilePath(source) ||
                    inputs.contains(where: { URL(fileURLWithPath: $0).matchesSourceKitFilePath(source) })
            else { return [] }
            let url = URL(fileURLWithPath: source)
            if files[source] == nil {
                files[source] = SwiftLintFile(path: url)
            }
            guard let name = files[source]?.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset))),
                  let function = name.parent?.as(FunctionDeclSyntax.self), function.name.id == name.id,
                  Self.canChange(function), Self.hasMatchingArguments(call, function: function)
            else { return [] }
            let parameters = function.signature.parameterClause.parameters
            return zip(call.arguments, parameters).compactMap { argument, parameter in
                guard argument.label == nil, let literal = argument.expression.as(BooleanLiteralExprSyntax.self),
                      parameter.firstName.tokenKind == .wildcard,
                      Self.isBoolean(parameter, in: url, arguments: compilerArguments),
                      !Self.isClearlyNamed(function.name.text, parameter: parameter, arity: call.arguments.count)
                else { return nil }
                let location = Location(file: file, position: literal.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private static func hasMatchingArguments(_ call: FunctionCallExprSyntax, function: FunctionDeclSyntax) -> Bool {
        let parameters = function.signature.parameterClause.parameters
        let count = call.arguments.count
        guard count <= parameters.count, !parameters.contains(where: { $0.ellipsis != nil }) else { return false }
        if count < parameters.count {
            guard parameters.prefix(count).allSatisfy({ $0.defaultValue == nil }),
                  parameters.dropFirst(count).allSatisfy({ $0.defaultValue != nil }) else { return false }
        }
        return zip(call.arguments, parameters).allSatisfy { arg, param in
            (arg.label?.text ?? "_").utf8.elementsEqual(param.firstName.text.utf8)
        }
    }

    private static func canChange(_ function: FunctionDeclSyntax) -> Bool {
        guard function.body != nil, function.attributes.isEmpty,
              !function.modifiers.contains(where: { ["override", "dynamic"].contains($0.name.text) })
        else { return false }
        var ancestor = function.parent
        while let node = ancestor {
            if node.is(ProtocolDeclSyntax.self) || node.is(ExtensionDeclSyntax.self) {
                return false
            }
            if let group = node.asProtocol((any DeclGroupSyntax).self), !group.attributes.isEmpty {
                return false
            }
            if let type = node.as(ClassDeclSyntax.self),
               !type.modifiers.contains(where: { $0.name.text == "final" }),
               !function.modifiers.contains(where: { ["private", "final", "static"].contains($0.name.text) }) {
                return false
            }
            ancestor = node.parent
        }
        return true
    }

    private static func isBoolean(_ parameter: FunctionParameterSyntax, in url: URL, arguments: [String]) -> Bool {
        if let name = parameter.secondName, name.tokenKind != .wildcard {
            return symbol(name, url, arguments)?.value["key.typeusr"] as? String == "$sSbD"
        }
        guard let type = parameter.type.as(IdentifierTypeSyntax.self)?.name ??
            parameter.type.as(MemberTypeSyntax.self)?.name else { return false }
        return symbol(type, url, arguments)?.symbolIdentifier == "s:Sb"
    }

    private static func isClearlyNamed(_ name: String, parameter: FunctionParameterSyntax, arity: Int) -> Bool {
        let function = name.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        if arity == 1, function.hasPrefix("set"), function.dropFirst(3).first?.isUppercase == true {
            return true
        }
        guard let flag = parameter.secondName?.text.trimmingCharacters(in: CharacterSet(charactersIn: "`")),
              let first = flag.first else { return false }
        return function == flag || function.hasSuffix(first.uppercased() + flag.dropFirst())
    }

    private static func symbol(_ token: TokenSyntax, _ path: URL, _ args: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}

private extension UnlabeledBooleanArgumentRule {
    final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.trailingClosure == nil, node.arguments.contains(where: {
                $0.label == nil && $0.expression.is(BooleanLiteralExprSyntax.self)
            }) else { return }
            calls.append(node)
        }
    }
}

private extension FunctionCallExprSyntax {
    var callee: TokenSyntax? {
        calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
            calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
    }
}
