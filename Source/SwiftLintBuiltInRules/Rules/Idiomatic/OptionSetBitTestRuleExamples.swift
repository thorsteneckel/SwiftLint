import SwiftLintCore

enum OptionSetBitTestRuleExamples {
    static let nonTriggeringExamples = #examples([
        """
        func hasBits(_ flags: UInt, _ mask: UInt) -> Bool { (flags & mask) != 0 }
        """,
        """
        struct Flags: OptionSet { let rawValue: UInt }
        func f(_ value: Flags, _ mask: Flags) -> Bool { !value.intersection(mask).isEmpty }
        """,
        """
        struct Flags: OptionSet { let rawValue: UInt }
        func f(_ value: Flags) -> Bool { (value.rawValue & 7) == 7 }
        """,
    ])

    static let triggeringExamples = #examples([
        """
        private struct Flags: OptionSet {
            let rawValue: UInt
            static let read = Self(rawValue: 1 << 2)
        }
        private func f(_ value: Flags) -> Bool {
            (value.rawValue & Flags.read.rawValue) ↓== 0
        }
        """,
        """
        private struct Flags: OptionSet { let rawValue: UInt }
        private func f(_ value: Flags, _ mask: Flags) -> Bool {
            (value.rawValue & mask.rawValue) ↓!= 0
        }
        """,
        """
        private struct Flags: OptionSet { let rawValue: UInt }
        private func f(_ value: Flags, _ mask: Flags) -> Bool {
            (value.rawValue & mask.rawValue) ↓== mask.rawValue
        }
        """,
    ])
}
