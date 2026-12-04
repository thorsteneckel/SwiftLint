import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Resolves explicitly selected TLS versions at an Apple minimum-version setter.
struct TLSMinimumVersionSources {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants

    func version(_ value: ExprSyntax, usedIn statement: ExprSyntax)
        -> (token: TokenSyntax, position: AbsolutePosition)? {
        var current = value
        var seen = Set<Int>()
        while let name = current.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = constants.initializer(for: name, in: path, arguments: arguments) {
                guard seen.insert(binding.offset).inserted else { return nil }
                current = binding.expression
            } else {
                guard let token = forwardedDefault(name, usedIn: statement) else { return nil }
                return (token, token.positionAfterSkippingLeadingTrivia)
            }
        }
        guard let token = current.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
        let position = current.id == value.id
            ? token.positionAfterSkippingLeadingTrivia
            : value.positionAfterSkippingLeadingTrivia
        return (token, position)
    }

    private func forwardedDefault(_ name: TokenSyntax, usedIn statement: ExprSyntax) -> TokenSyntax? {
        guard let item = statement.parent?.as(CodeBlockItemSyntax.self),
              let block = item.parent?.parent?.as(CodeBlockSyntax.self),
              let function = block.parent?.as(FunctionDeclSyntax.self),
              block.statements.prefix(while: { $0.id != item.id }).allSatisfy(isSetup) else { return nil }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64,
              let parameter = function.signature.parameterClause.parameters.first(where: {
                  Int64(($0.secondName ?? $0.firstName).positionAfterSkippingLeadingTrivia.utf8Offset) == offset
              }) else { return nil }
        return parameter.defaultValue?.value.as(MemberAccessExprSyntax.self)?.declName.baseName
    }

    private func isSetup(_ item: CodeBlockItemSyntax) -> Bool {
        if let decl = item.item.as(VariableDeclSyntax.self) {
            return decl.bindingSpecifier.tokenKind == .keyword(.let) && decl.attributes.isEmpty &&
                decl.bindings.allSatisfy { $0.initializer?.value.is(DeclReferenceExprSyntax.self) == true }
        }
        guard let set = item.item.as(InfixOperatorExprSyntax.self), set.operator.is(AssignmentExprSyntax.self),
              set.rightOperand.is(BooleanLiteralExprSyntax.self),
              let member = set.leftOperand.as(MemberAccessExprSyntax.self),
              member.base?.is(DeclReferenceExprSyntax.self) == true,
              let sink = ResolvedSymbolPath(at: member.declName.baseName, in: path, compilerArguments: arguments)
        else { return false }
        return sink.components == ["Foundation", "URLSessionConfiguration", member.declName.baseName.text]
    }
}
