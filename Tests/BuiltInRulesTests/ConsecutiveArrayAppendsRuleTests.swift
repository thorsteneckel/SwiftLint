import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConsecutiveArrayAppendsRuleTests {
    @Test
    func groupsRelatedLiteralsAndRetainsObservableReservedCapacity() throws {
        let config = try #require(makeConfig(["severity": "error"], "consecutive_array_appends"))
        let source = #"""
            func count() -> Int {
                var values: [Int16] = []
                values.append(1)
                values.append(-2)
                values.append(3)
                return values.count
            }
            func make() -> [String] {
                var names = ["first"]
                names.reserveCapacity(3)
                names.append("middle")
                names.append("last")
                return names
            }
            func flag() -> Bool? {
                var values: [Bool] = []
                values.append(true); values.append(false)
                return values.last
            }
            func grouped() -> Int {
                var values: [UInt8] = []
                values.append(1)
                values.append(2)

                values.append(3)
                values.append(4)
                return values.count
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [3, 11, 17, 22, 25])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesInterveningEffectsGroupBoundariesAndEscapingStorage() throws {
        let config = try #require(makeConfig(nil, "consecutive_array_appends"))
        let source = #"""
            func escaped() -> [Int] {
                var values = [1]
                values.reserveCapacity(2)
                values.append(2); values.append(3)
                return values
            }
            func boundaries() {
                var ids = [1]
                ids.append(2) // End of first group.
                ids.append(3)

                ids.append(4)
                ids.append(ids.count)
                ids.append(5)
                print(ids.count)
                ids.append(6)
            }
            func inspect() -> Int {
                var values: [Int] = []
                values.append(1); values.append(2)
                return `values`.capacity
            }
            func observed() {
                var values: [Int] = [] { didSet { print(values.count) } }
                values.append(1); values.append(2)
            }
            func change(_ values: inout [Int]) { values.append(1); values.append(2) }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesUserOverloadsLiteralConversionsAndInterpolation() throws {
        let config = try #require(makeConfig(nil, "consecutive_array_appends"))
        let source = #"""
            extension Array where Element == Int {
                mutating func append(_ value: Int) { self = [value] }
            }
            extension Array where Element == Bool {
                mutating func append(contentsOf values: [Bool]) { self = values }
            }
            struct Custom: ExpressibleByIntegerLiteral {
                init(integerLiteral value: Int) { print(value) }
            }
            prefix func + (number: Int8) -> Int8 { print(number); return number }
            func update(_ id: String) {
                var signed: [Int8] = []
                signed.append(+1); signed.append(+2)
                var nums = [0]
                nums.append(1); nums.append(2)
                var flags = [false]
                flags.append(true); flags.append(false)
                var custom: [Custom] = []
                custom.append(1); custom.append(2)
                var words = [""]
                words.append("\(id)"); words.append("end")
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
