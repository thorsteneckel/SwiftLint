import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Follow identifiers through immutable and optional bindings to Foundation's read-only resource property.
final class FileResourceIdentifierComparisons: SyntaxVisitor {
    var comparisons = [InfixOperatorExprSyntax]()
    private var initializers = [Int: ExprSyntax]()

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["===", "!==", "==", "!="].contains(token.text) else { return }
        comparisons.append(node)
    }

    override func visitPost(_ node: VariableDeclSyntax) {
        guard node.bindingSpecifier.tokenKind == .keyword(.let), node.attributes.isEmpty else { return }
        for binding in node.bindings where binding.accessorBlock == nil {
            if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
               let value = binding.initializer?.value {
                initializers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = value
            }
        }
    }

    override func visitPost(_ node: OptionalBindingConditionSyntax) {
        guard node.bindingSpecifier.tokenKind == .keyword(.let),
              let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier, let value = node.initializer?.value
        else { return }
        initializers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = value
    }

    func reason(
        for node: InfixOperatorExprSyntax, file: URL, args: [String], types: SourceKitExpressionTypes
    ) -> String? {
        guard let operation = node.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return nil }
        let pointer = operation.text == "===" || operation.text == "!=="
        let symbol = "\(operation.text)(_:_:)"
        guard pointer || optionalValuesCanBeMissing(node, types: types),
              operation.refersToStandardLibrarySymbol(named: symbol, in: file, compilerArguments: args),
              isIdentifier(node.leftOperand, file: file, args: args, types: types),
              isIdentifier(node.rightOperand, file: file, args: args, types: types) else { return nil }
        return pointer
            ? "Compare file resource identifier values with isEqual(_:) after handling unavailable identifiers"
            : "Handle unavailable file resource identifiers before comparing the two identifier values"
    }

    private func isIdentifier(
        _ expression: ExprSyntax, file: URL, args: [String], types: SourceKitExpressionTypes
    ) -> Bool {
        var current = expression
        var visited = Set<Int>()
        while true {
            if let ref = current.as(DeclReferenceExprSyntax.self) {
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: file.filepath, offset: ByteCount(ref.baseName.positionAfterSkippingLeadingTrivia),
                    arguments: args
                )
                guard let info = try? request.sendIfNotDisabled(),
                      file.matchesSourceKitFilePath(info["key.filepath"] as? String),
                      let offset = info["key.offset"] as? Int64, visited.insert(Int(offset)).inserted,
                      let value = initializers[Int(offset)] else { return false }
                current = value
            } else if let tuple = current.as(TupleExprSyntax.self), let only = tuple.elements.onlyElement,
                      only.label == nil, only.trailingComma == nil {
                current = only.expression
            } else if let attempt = current.as(TryExprSyntax.self) {
                current = attempt.expression
            } else if let cast = current.as(AsExprSyntax.self), cast.questionOrExclamationMark?.text != "!",
                      let type = cast.type.lastToken(viewMode: .sourceAccurate), type.text == "NSObject",
                      type.refersToSystemSymbol(named: "NSObject", inModules: ["ObjectiveC", "ObjectiveC.NSObject"],
                                                in: file, compilerArguments: args) {
                current = cast.expression
            } else {
                guard let member = current.as(MemberAccessExprSyntax.self), let base = member.base,
                      types[base] == "Foundation.URLResourceValues",
                      member.declName.baseName.text == "fileResourceIdentifier" else { return false }
                return member.declName.baseName.refersToSystemSymbol(
                    named: "fileResourceIdentifier", inModules: ["Foundation", "FoundationEssentials"],
                    in: file, compilerArguments: args
                )
            }
        }
    }

    private func optionalValuesCanBeMissing(_ node: InfixOperatorExprSyntax, types: SourceKitExpressionTypes) -> Bool {
        let optionalObject = "Swift.Optional<ObjectiveC.NSObject>"
        guard types[node.leftOperand] == optionalObject, types[node.rightOperand] == optionalObject
        else { return false }
        let item: CodeBlockItemSyntax?
        if let returned = node.parent?.as(ReturnStmtSyntax.self) {
            item = returned.parent?.as(CodeBlockItemSyntax.self)
        } else {
            item = node.parent?.as(CodeBlockItemSyntax.self)
        }
        guard let item, let list = item.parent?.as(CodeBlockItemListSyntax.self),
              list.parent?.parent?.is(FunctionDeclSyntax.self) == true,
              list.prefix(while: { $0.id != item.id }).allSatisfy({ $0.item.is(VariableDeclSyntax.self) })
        else { return false }
        // A prior use can have established that an optional is present, including through a precondition.
        for operand in [node.leftOperand, node.rightOperand] {
            if let name = operand.as(DeclReferenceExprSyntax.self)?.baseName.text {
                let uses = list.tokens(viewMode: .sourceAccurate).filter { $0.text == name }
                guard uses.count == 2 else { return false }
            }
        }
        return list.tokens(viewMode: .sourceAccurate).filter { $0.text == "fileResourceIdentifier" }.count == 2
    }
}
