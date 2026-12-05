import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A selector comparison and the strong stored target returned on a match.
struct OptionalSelectorBranch {
    let member: MemberAccessExprSyntax
    let receiver: TokenSyntax
    let parameter: TokenSyntax
    let comparison: Comparison

    enum Comparison {
        case equality(TokenSyntax)
        case pattern(SwitchExprSyntax, MacroExpansionExprSyntax)
    }

    private init?(
        _ selector: ExprSyntax, returned: CodeBlockItemListSyntax, parameter: TokenSyntax, comparison: Comparison
    ) {
        guard let macro = selector.as(MacroExpansionExprSyntax.self), macro.macroName.text == "selector",
              let argument = macro.arguments.onlyElement, argument.label == nil,
              let member = argument.expression.as(MemberAccessExprSyntax.self),
              let value = returned.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression else { return nil }
        if let direct = value.as(DeclReferenceExprSyntax.self) {
            receiver = direct.baseName
        } else if let access = value.as(MemberAccessExprSyntax.self), access.base?.trimmedDescription == "self" {
            receiver = access.declName.baseName
        } else {
            return nil
        }
        self.member = member
        self.parameter = parameter
        self.comparison = comparison
    }

    static func branches(in method: FunctionDeclSyntax) -> [Self] {
        var branches = [Self]()
        for item in method.body?.statements ?? [] {
            let expression = item.item.as(ExpressionStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
            if let statement = expression?.as(IfExprSyntax.self), statement.elseBody == nil {
                guard let match = equalityBranch(statement) else { break }
                branches.append(match)
            } else if let statement = expression?.as(SwitchExprSyntax.self),
                      let parameter = statement.subject.as(DeclReferenceExprSyntax.self)?.baseName {
                branches += switchBranches(statement, parameter: parameter)
                break
            } else {
                break
            }
        }
        return branches
    }

    private static func switchBranches(_ statement: SwitchExprSyntax, parameter: TokenSyntax) -> [Self] {
        var branches = [Self]()
        for element in statement.cases {
            guard let clause = element.as(SwitchCaseSyntax.self),
                  let items = clause.label.as(SwitchCaseLabelSyntax.self)?.caseItems else { break }
            for item in items {
                guard item.whereClause == nil, let expr = item.pattern.as(ExpressionPatternSyntax.self)?.expression,
                      let selector = expr.as(MacroExpansionExprSyntax.self),
                      let branch = Self(expr, returned: clause.statements, parameter: parameter,
                                        comparison: .pattern(statement, selector)) else { return branches }
                branches.append(branch)
            }
        }
        return branches
    }

    private static func equalityBranch(_ statement: IfExprSyntax) -> Self? {
        guard let condition = statement.conditions.onlyElement?.condition.as(ExprSyntax.self),
              let expression = condition.as(InfixOperatorExprSyntax.self),
              let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              token.text == "==" else { return nil }
        let left = expression.leftOperand
        let right = expression.rightOperand
        for (reference, selector) in [(left, right), (right, left)] {
            if let name = reference.as(DeclReferenceExprSyntax.self)?.baseName {
                return Self(selector, returned: statement.body.statements, parameter: name,
                            comparison: .equality(token))
            }
        }
        return nil
    }

    func usesStandardComparison(in file: URL, arguments: [String], bytes: [UInt8]) -> Bool {
        switch comparison {
        case let .equality(token):
            return token.refersToStandardLibrarySymbol(named: "==(_:_:)", in: file, compilerArguments: arguments)
        case let .pattern(statement, selector):
            let start = statement.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = statement.endPositionBeforeTrailingTrivia.utf8Offset
            guard end <= bytes.count else { return false }
            let prefix = "if " + selector.trimmedDescription + " "
            let replacement = prefix + "~= " + parameter.text + " { return nil }\nreturn nil"
            var preview = bytes
            preview.replaceSubrange(start..<end, with: replacement.utf8)
            guard let text = String(bytes: preview, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(text, replacing: file, compilerArguments: arguments) { path, args in
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: ByteCount(start + prefix.utf8.count), arguments: args
                )
                guard let info = try? request.sendIfNotDisabled() else { return false }
                return info["key.is_system"]?.isEqualTo(true) == true && info["key.modulename"] as? String == "Swift" &&
                    info["key.name"] as? String == "~=(_:_:)"
            }
        }
    }
}
