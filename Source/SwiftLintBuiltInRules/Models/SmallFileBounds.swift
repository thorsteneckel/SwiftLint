import SwiftSyntax

/// Facts established before a complete file read; each property and operator is subsequently resolved with SourceKit.
struct SmallFileBounds {
    private let url: String
    private var metadata: String?
    private var sizeName: String?
    private var fileURL = false
    private var regular = false
    private var checks = [(TokenSyntax, String, Set<String>)]()
    private(set) var limit = -1

    init?(_ items: [CodeBlockItemSyntax], url: String) {
        self.url = url
        for item in items {
            if let check = item.item.as(GuardStmtSyntax.self) {
                for part in check.conditions {
                    if let expr = part.condition.as(ExprSyntax.self) {
                        guard condition(expr) else { return nil }
                    } else if let binding = part.condition.as(OptionalBindingConditionSyntax.self),
                              binding.bindingSpecifier.tokenKind == .keyword(.let),
                              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                              let value = binding.initializer?.value, store(name.text, value: value, optional: true) {
                        continue
                    } else {
                        return nil
                    }
                }
            } else if let declaration = item.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                      declaration.modifiers.isEmpty, declaration.bindingSpecifier.tokenKind == .keyword(.let),
                      let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let value = binding.initializer?.value, store(name.text, value: value, optional: false) {
                continue
            } else {
                return nil
            }
        }
        guard fileURL, regular, limit >= 0 else { return nil }
    }

    private mutating func store(_ name: String, value: ExprSyntax, optional: Bool) -> Bool {
        guard name != url, name != metadata, name != sizeName else { return false }
        if optional, let field = property(value, of: metadata, named: "fileSize"), sizeName == nil {
            sizeName = name
            checks.append((field, "fileSize", Self.foundation))
            return true
        }
        guard metadata == nil, let attempt = value.as(TryExprSyntax.self),
              attempt.questionOrExclamationMark?.text == (optional ? "?" : nil),
              let call = attempt.expression.as(FunctionCallExprSyntax.self),
              let method = property(call.calledExpression, of: url, named: "resourceValues"),
              let arg = call.arguments.onlyElement, arg.label?.text == "forKeys",
              let list = arg.expression.as(ArrayExprSyntax.self)?.elements else { return false }
        let keys = list.compactMap { $0.expression.as(MemberAccessExprSyntax.self)?.declName.baseName }
        for name in ["fileSizeKey", "isRegularFileKey"] {
            guard let token = keys.first(where: { $0.text == name }) else { return false }
            checks.append((token, name, ["Foundation", "Foundation.NSURL"]))
        }
        metadata = name
        checks.append((method, "resourceValues(forKeys:)", Self.foundation))
        return true
    }

    private static let foundation: Set<String> = ["Foundation", "FoundationEssentials"]

    private func property(_ value: ExprSyntax, of owner: String?, named name: String) -> TokenSyntax? {
        guard let owner, let field = value.as(MemberAccessExprSyntax.self), field.declName.baseName.text == name,
              field.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == owner else { return nil }
        return field.declName.baseName
    }

    private mutating func condition(_ value: ExprSyntax) -> Bool {
        if let field = property(value, of: url, named: "isFileURL") {
            fileURL = true
            checks.append((field, "isFileURL", Self.foundation))
            return true
        }
        guard let infix = value.as(InfixOperatorExprSyntax.self),
              let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return false }
        checks.append((operation, "\(operation.text)(_:_:)", ["Swift"]))
        if operation.text == "&&" {
            return condition(infix.leftOperand) && condition(infix.rightOperand)
        }
        if operation.text == "==", let field = property(infix.leftOperand, of: metadata, named: "isRegularFile"),
           infix.rightOperand.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" {
            regular = true
            checks.append((field, "isRegularFile", Self.foundation))
            return true
        }
        guard let name = sizeName, infix.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == name,
              ["<", "<="].contains(operation.text), let bytes = intValue(infix.rightOperand), bytes > 0
        else { return false }
        let maximum = operation.text == "<" ? bytes - 1 : bytes
        limit = limit < 0 ? maximum : min(limit, maximum)
        return true
    }

    private mutating func intValue(_ value: ExprSyntax) -> Int? {
        func literal(_ expression: ExprSyntax) -> Int? {
            guard let text = expression.as(IntegerLiteralExprSyntax.self)?.literal.text else { return nil }
            return Int(text.filter { $0 != "_" })
        }
        if let number = literal(value) {
            return number
        }
        guard let product = value.as(InfixOperatorExprSyntax.self),
              let operation = product.operator.as(BinaryOperatorExprSyntax.self)?.operator, operation.text == "*",
              let lhs = literal(product.leftOperand), let rhs = literal(product.rightOperand) else { return nil }
        let (result, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        checks.append((operation, "*(_:_:)", ["Swift"]))
        return overflow ? nil : result
    }

    func matches(symbols: FoundationFileSymbols) -> Bool {
        checks.allSatisfy { token, name, modules in
            token.refersToSystemSymbol(
                named: name, inModules: modules, in: symbols.path, compilerArguments: symbols.arguments
            )
        }
    }
}
