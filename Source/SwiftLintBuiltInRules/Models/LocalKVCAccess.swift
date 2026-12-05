import Foundation
import SwiftParser
import SwiftSyntax

struct LocalKVCSource {
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes
    let bytes: [UInt8]
}

/// A typed KVC access in a synchronous instance method or a top-level function with a proven receiver.
struct LocalKVCAccess {
    enum Operation {
        case read(AsExprSyntax)
        case write(ExprSyntax)
    }

    let call: FunctionCallExprSyntax
    let function: FunctionDeclSyntax
    let receiver: TokenSyntax?
    var target: String { (receiver?.text ?? "self") + "." + key }
    let method: TokenSyntax
    let key: String
    let operation: Operation

    init?(_ call: FunctionCallExprSyntax) {
        guard !call.hasError, call.trailingClosure == nil, let arg = call.arguments.last,
              arg.label?.text == "forKey",
              let key = arg.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let method = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              !key.isEmpty, key.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                      (48...57).contains($0) || $0 == 95
              }) else { return nil }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
            guard let ref = member.base?.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
            receiver = ref
        } else {
            guard call.calledExpression.is(DeclReferenceExprSyntax.self) else { return nil }
            receiver = nil
        }
        guard let boundary = sequence(first: Syntax(call), next: \.parent).first(where: {
            $0.is(ClosureExprSyntax.self) || $0.is(FunctionDeclSyntax.self) || $0.is(AccessorDeclSyntax.self)
        }), let function = boundary.as(FunctionDeclSyntax.self), function.attributes.isEmpty,
              function.signature.effectSpecifiers?.asyncSpecifier == nil, function.genericParameterClause == nil,
              !function.modifiers.contains(where: { ["static", "class", "nonisolated"].contains($0.name.text) })
        else { return nil }
        if method.text == "value", call.arguments.count == 1, let cast = call.parent?.as(AsExprSyntax.self),
           cast.questionOrExclamationMark != nil {
            operation = .read(cast)
        } else if method.text == "setValue", call.arguments.count == 2, let value = call.arguments.first,
                  value.label == nil, call.parent?.is(CodeBlockItemSyntax.self) == true {
            operation = .write(value.expression)
        } else {
            return nil
        }
        self.call = call
        self.function = function
        self.method = method
        self.key = key
    }

    func matches(
        in source: LocalKVCSource, classes: [ClassDeclSyntax], extensions: [ExtensionDeclSyntax]
    ) -> Bool {
        let path = source.path
        let arguments = source.arguments
        let api = method.text == "value" ? "value(forKey:)" : "setValue(_:forKey:)"
        guard let owner = owner(in: classes, path: path, arguments: arguments),
              let property = LocalKVCProperty(key, owner: owner, extensions: extensions),
              property.superclass.refersToSystemSymbol(
                  named: "NSObject", inModules: ["ObjectiveC.NSObject"], in: path, compilerArguments: arguments
              ), method.refersToSystemSymbol(
                  named: api, inModules: ["Foundation.NSKeyValueCoding"], in: path, compilerArguments: arguments
              ), let canonical = LocalKVCProperty.canonicalType(property.type, path: path, arguments: arguments)
        else { return false }
        return verifies(property, canonical: canonical, source: source)
    }

    private func owner(in classes: [ClassDeclSyntax], path: URL, arguments: [String]) -> ClassDeclSyntax? {
        if receiver == nil || receiver?.tokenKind == .keyword(.self) {
            return function.parent?.parent?.parent?.parent?.as(ClassDeclSyntax.self)
        }
        guard function.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
              !arguments.contains(where: { $0.contains("default-isolation") }), let receiver,
              let param = parameter(for: receiver, path: path, arguments: arguments),
              let name = param.type.as(IdentifierTypeSyntax.self)?.name else { return nil }
        return classes.first { type in
            type.name.text == name.text && LocalKVCProperty.selects(
                name, offset: type.name.positionAfterSkippingLeadingTrivia.utf8Offset, path: path, arguments: arguments
            )
        }
    }

    private func parameter(for token: TokenSyntax, path: URL, arguments: [String]) -> FunctionParameterSyntax? {
        function.signature.parameterClause.parameters.first { param in
            let name = param.secondName ?? param.firstName
            return name.text == token.text && param.attributes.isEmpty && param.modifiers.isEmpty &&
                LocalKVCProperty.selects(token, offset: name.positionAfterSkippingLeadingTrivia.utf8Offset,
                                         path: path, arguments: arguments)
        }
    }

    private func verifies(
        _ property: LocalKVCProperty, canonical: String, source: LocalKVCSource
    ) -> Bool {
        let path = source.path
        let arguments = source.arguments
        let expression: ExprSyntax
        let replacement: String
        switch operation {
        case let .read(cast):
            guard source.types[cast] == canonical,
                  let targetType = LocalKVCProperty.canonicalType(cast.type, path: path, arguments: arguments)
            else { return false }
            let expected = cast.questionOrExclamationMark?.text == "?" ? "Swift.Optional<\(targetType)>" : targetType
            guard canonical == expected else { return false }
            expression = ExprSyntax(cast)
            replacement = target
        case let .write(value):
            if value.is(NilLiteralExprSyntax.self) {
                guard canonical.hasPrefix("Swift.Optional<") else { return false }
            } else {
                guard let variable = value.as(DeclReferenceExprSyntax.self)?.baseName,
                      let param = parameter(for: variable, path: path, arguments: arguments),
                      LocalKVCProperty.canonicalType(param.type, path: path, arguments: arguments) == canonical
                else { return false }
            }
            expression = ExprSyntax(call)
            replacement = "\(target) = \(value.trimmedDescription)"
        }
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= source.bytes.count,
              let parsed = Parser.parse(source: replacement).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let projected = parsed.detached.with(\.leadingTrivia, .spaces(start))
        let member = projected.as(MemberAccessExprSyntax.self) ??
            projected.as(SequenceExprSyntax.self)?.elements.first?.as(MemberAccessExprSyntax.self)
        guard let member else { return false }
        var preview = source.bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        let original = property.name.positionAfterSkippingLeadingTrivia.utf8Offset
        let expected = original >= end ? original + replacement.utf8.count - (end - start) : original
        return SourceKitEditorPreview.verify(text, replacing: path, compilerArguments: arguments) { file, args in
            let projectedTypes = SourceKitExpressionTypes(file: file, compilerArguments: args)
            return projectedTypes[member] == canonical && LocalKVCProperty.selects(
                member.declName.baseName, offset: expected, path: file, arguments: args
            )
        }
    }
}
