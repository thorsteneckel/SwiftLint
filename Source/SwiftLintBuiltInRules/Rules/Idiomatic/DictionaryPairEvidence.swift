import SwiftSyntax

enum DictionaryPairEvidence {
    static let integers = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
    static let scalars = integers.union(["Swift.Bool", "Swift.Float", "Swift.Double"])

    static func integerKeys(_ expression: ArrayExprSyntax) -> [UInt64]? {
        var keys = [UInt64]()
        for element in expression.elements {
            guard let pair = element.expression.as(TupleExprSyntax.self), pair.elements.count == 2,
                  let first = pair.elements.first?.expression.as(IntegerLiteralExprSyntax.self),
                  pair.elements.last?.expression.is(IntegerLiteralExprSyntax.self) == true,
                  let key = UInt64(first.literal.text) else { return nil }
            keys.append(key)
        }
        return keys
    }
}
