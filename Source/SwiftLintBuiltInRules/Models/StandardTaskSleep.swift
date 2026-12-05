import Foundation
import SwiftLintCore
import SwiftSyntax

/// Resolves relative Task sleeps whose duration is explicit in the source.
struct StandardTaskSleep {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants

    func exceeds(_ seconds: UInt64, call: FunctionCallExprSyntax) -> Bool {
        guard let name = call.calledExpression.lastToken(viewMode: .sourceAccurate), name.text == "sleep",
              let symbol = resolved(name), let first = call.arguments.first,
              !call.arguments.contains(where: { $0.label?.text == "clock" }) else { return false }
        var seen = Set<Int>()
        guard let value = constants.value(of: first.expression, in: path, arguments: arguments, visited: &seen)
        else { return false }
        switch symbol {
        case ["Swift", "Task", "sleep(nanoseconds:)"]:
            if let number = value.as(IntegerLiteralExprSyntax.self).flatMap(unsignedInteger) {
                return exceeds(seconds, amount: number, unitsPerSecond: 1_000_000_000)
            }
            guard let member = value.as(MemberAccessExprSyntax.self),
                  resolved(member.declName.baseName) == ["Swift", "UInt64", "max"] else { return false }
            return exceeds(seconds, amount: .max, unitsPerSecond: 1_000_000_000)
        case ["Swift", "Task", "sleep(for:tolerance:clock:)"]:
            return durationExceeds(seconds, value: value)
        default:
            return false
        }
    }

    private func durationExceeds(_ seconds: UInt64, value: ExprSyntax) -> Bool {
        guard let factory = value.as(FunctionCallExprSyntax.self),
              let name = factory.calledExpression.lastToken(viewMode: .sourceAccurate),
              let symbol = resolved(name), symbol.count == 3, symbol.prefix(2) == ["Swift", "Duration"],
              let argument = factory.arguments.onlyElement?.expression else { return false }
        let scales: [String: UInt64] = [
            "seconds(_:)": 1,
            "milliseconds(_:)": 1000,
            "microseconds(_:)": 1_000_000,
            "nanoseconds(_:)": 1_000_000_000,
        ]
        guard let scale = scales[symbol[2]] else { return false }
        if let integer = argument.as(IntegerLiteralExprSyntax.self).flatMap(unsignedInteger) {
            return exceeds(seconds, amount: integer, unitsPerSecond: scale)
        }
        guard let literal = argument.as(FloatLiteralExprSyntax.self)?.literal.text,
              let number = Double(literal.replacingOccurrences(of: "_", with: "")),
              number >= 0, number < Double(Int64.max), let threshold = Int64(exactly: seconds) else { return false }
        let duration: Duration
        switch scale {
        case 1: duration = .seconds(number)
        case 1000: duration = .milliseconds(number)
        case 1_000_000: duration = .microseconds(number)
        default:
            guard let whole = Int64(exactly: number) else { return false }
            duration = .nanoseconds(whole)
        }
        return duration > .seconds(threshold)
    }

    private func exceeds(_ seconds: UInt64, amount: UInt64, unitsPerSecond: UInt64) -> Bool {
        let (whole, remainder) = amount.quotientAndRemainder(dividingBy: unitsPerSecond)
        return whole > seconds || (whole == seconds && remainder > 0)
    }

    private func unsignedInteger(_ literal: IntegerLiteralExprSyntax) -> UInt64? {
        let text = literal.literal.text.replacingOccurrences(of: "_", with: "").lowercased()
        let (leader, radix) = [("0x", 16), ("0o", 8), ("0b", 2)].first { text.hasPrefix($0.0) } ?? ("", 10)
        return UInt64(text.dropFirst(leader.count), radix: radix)
    }

    private func resolved(_ name: TokenSyntax) -> [String]? {
        ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments, requiringSystem: true)?.components
    }
}
