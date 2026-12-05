import Foundation
import SwiftSyntax

extension ExprSyntax {
    /// The signed 64-bit value of a standalone Swift integer literal, including radix prefixes.
    var signedIntegerLiteralValue: Int64? {
        let prefix = `as`(PrefixOperatorExprSyntax.self)
        guard prefix == nil || prefix?.operator.text == "-",
              let literal = (prefix?.expression ?? self).as(IntegerLiteralExprSyntax.self) else { return nil }
        let text = literal.literal.text.replacingOccurrences(of: "_", with: "")
        let (leader, radix) = [("0x", 16), ("0b", 2), ("0o", 8)].first { text.hasPrefix($0.0) } ?? ("", 10)
        return Int64((prefix == nil ? "" : "-") + text.dropFirst(leader.count), radix: radix)
    }
}
