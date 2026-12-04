import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PlainTextInterpolation {
    struct Segment {
        let name: String
        let type: String
        let identifier: String
        let parenthesis: Int
    }

    let text: String
    let firstOperator: AbsolutePosition
    let segments: [Segment]

    init?(_ operation: InfixOperatorExprSyntax, context: PlainTextContext, inputs: PlainTextInputs) {
        guard !operation.hasError, !operation.tokens(viewMode: .sourceAccurate).contains(where: {
            $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
        }) else { return nil }
        var pending = [ExprSyntax(operation)]
        var text = "\""
        var segments = [Segment]()
        var first: AbsolutePosition?
        var hasText = false
        while let operand = pending.popLast() {
            if let infix = operand.as(InfixOperatorExprSyntax.self),
               let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator {
                let position = token.positionAfterSkippingLeadingTrivia
                guard token.text == "+",
                      context.systemIdentifiers(at: position.utf8Offset).contains("s:SS1poiyS2S_SStFZ"),
                      context.types[infix.leftOperand] == "Swift.String",
                      context.types[infix.rightOperand] == "Swift.String" else { return nil }
                first = min(first ?? position, position)
                pending.append(contentsOf: [infix.rightOperand, infix.leftOperand])
            } else if let group = operand.as(TupleExprSyntax.self), let only = group.elements.onlyElement,
                      only.label == nil, only.trailingComma == nil {
                pending.append(only.expression)
            } else if let literal = operand.as(StringLiteralExprSyntax.self),
                      let value = literal.representedLiteralValue {
                let encoded = String(reflecting: value)
                let item = Parser.parse(source: encoded).statements.onlyElement?.item
                let decoded = item?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
                guard decoded?.utf8.elementsEqual(value.utf8) == true else { return nil }
                text += encoded.dropFirst().dropLast()
                hasText = hasText || !value.isEmpty
            } else {
                guard let segment = Self.segment(for: operand, parenthesis: text.utf8.count + 1,
                                                 in: context, inputs: inputs) else { return nil }
                segments.append(segment)
                text += "\\(" + segment.name + ")"
            }
        }
        guard hasText, !segments.isEmpty, let first else { return nil }
        self.text = text + "\""
        self.firstOperator = first
        self.segments = segments
    }

    func matches(in context: PlainTextContext, start: Int, requireAppends: Bool) -> Bool {
        let standard = "s:s26DefaultStringInterpolationV06appendC0yyxs06CustomB11Convertible"
        return segments.allSatisfy { segment in
            let parenthesis = start + segment.parenthesis
            let operand = parenthesis + 1
            guard context.types[operand..<(operand + segment.name.utf8.count)] == segment.type,
                  context.symbol(at: operand)?.usr == segment.identifier else { return false }
            let append = standard + (segment.type == "Swift.String" ? "Rzs20TextOutputStreamableRzlF" : "RzlF")
            return !requireAppends || context.systemIdentifiers(at: parenthesis).contains(append)
        }
    }

    private static func segment(
        for operand: ExprSyntax, parenthesis: Int, in context: PlainTextContext, inputs: PlainTextInputs
    ) -> Segment? {
        let value: ExprSyntax
        if let conversion = operand.as(FunctionCallExprSyntax.self) {
            guard let argument = conversion.arguments.onlyElement, argument.label == nil,
                  conversion.trailingClosure == nil,
                  let type = conversion.calledExpression.lastToken(viewMode: .sourceAccurate),
                  type.text == "String", isStringInitializer(type, in: context),
                  let numeric = context.types[argument.expression], integers.contains(numeric) else { return nil }
            value = argument.expression
        } else {
            guard context.types[operand] == "Swift.String" else { return nil }
            value = operand
        }
        guard let reference = value.as(DeclReferenceExprSyntax.self)?.baseName,
              let type = context.types[value], inputs.contains(reference, in: context),
              let identifier = context.symbol(at: reference.positionAfterSkippingLeadingTrivia.utf8Offset)?.usr
        else { return nil }
        return Segment(name: reference.text, type: type, identifier: identifier, parenthesis: parenthesis)
    }

    private static func isStringInitializer(_ type: TokenSyntax, in context: PlainTextContext) -> Bool {
        context.systemIdentifiers(at: type.positionAfterSkippingLeadingTrivia.utf8Offset)
            .contains("s:SSySSxcs25LosslessStringConvertibleRzlufc")
    }

    private static let integers = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}
