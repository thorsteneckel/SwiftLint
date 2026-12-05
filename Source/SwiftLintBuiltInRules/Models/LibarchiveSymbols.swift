import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Matches libarchive's C ABI only in the Clang modules chosen by the Swift target.
struct LibarchiveSymbols {
    let path: URL
    let arguments: [String]
    let modules: Set<String>

    func function(_ call: FunctionCallExprSyntax) -> String? {
        guard let token = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              token.text.hasPrefix("archive_"), let declaration = cursor(token),
              let module = declaration.moduleName, modules.contains(module),
              declaration.symbolIdentifier == "c:@F@" + token.text else { return nil }
        return token.text
    }

    func reference(_ expression: ExprSyntax?) -> String? {
        guard let reference = expression?.as(DeclReferenceExprSyntax.self) else { return nil }
        return cursor(reference.baseName)?.symbolIdentifier
    }

    func cursor(_ token: TokenSyntax) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }

    static func directCall(_ item: CodeBlockItemSyntax) -> FunctionCallExprSyntax? {
        if let call = item.item.as(FunctionCallExprSyntax.self) {
            return call
        }
        if let assignment = item.item.as(InfixOperatorExprSyntax.self),
           assignment.operator.is(AssignmentExprSyntax.self),
           assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
            return assignment.rightOperand.as(FunctionCallExprSyntax.self)
        }
        return item.item.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self)
    }
}
