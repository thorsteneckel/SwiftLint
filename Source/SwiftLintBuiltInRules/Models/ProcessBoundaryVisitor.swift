import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Finds calls to selected function names, optionally skipping the conventional Swift entry point.
class ProcessBoundaryVisitor: SyntaxVisitor {
    let functionNames: Set<String>
    private let skippingEntryPoint: Bool
    var references = [TokenSyntax]()

    init(functionNames: Set<String>, skippingEntryPoint: Bool = true) {
        self.skippingEntryPoint = skippingEntryPoint
        self.functionNames = functionNames
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard skippingEntryPoint, node.name.text == "main", node.modifiers.contains(keyword: .static),
              node.signature.parameterClause.parameters.isEmpty,
              let owner = node.parent?.parent?.parent?.as(MemberBlockSyntax.self)?.parent,
              owner.asProtocol((any DeclGroupSyntax).self)?.attributes.contains(attributeNamed: "main") == true
        else { return .visitChildren }
        return .skipChildren
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        var callee = node.calledExpression
        while let tuple = callee.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
              element.label == nil, element.trailingComma == nil {
            callee = element.expression
        }
        let token = callee.as(DeclReferenceExprSyntax.self)?.baseName ??
            callee.as(MemberAccessExprSyntax.self)?.declName.baseName
        if let token, functionNames.contains(token.text) {
            references.append(token)
        }
    }
}

extension TokenSyntax {
    /// Matches the C declaration identity across system SDK module and submodule names.
    func refersToSystemCFunction(in file: URL, compilerArguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset),
            arguments: compilerArguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true && info["key.usr"]?.isEqualTo("c:@F@" + text) == true
    }
}
