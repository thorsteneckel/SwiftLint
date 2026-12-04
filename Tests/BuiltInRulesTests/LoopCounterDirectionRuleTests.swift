import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LoopCounterDirectionRuleTests {
    @Test
    func checksSignedStepsReversedComparisonsAndInitialConditions() throws {
        let config = try #require(makeConfig(["severity": "error"], "loop_counter_direction"))
        let code = """
            typealias Count = Int16
            func f() {
                var i = 0; while i < 10 { print(i); i -= 2 }
                var j: Count = 5; repeat { j -= -2 } while 0 < j
                var k = 0xA; while k >= 0xA { k += 0b10 }
                var n = -7; while -1 > n { n += -0x2 }
                var x = 0; while x < 10 { x += 3 }
                var y = 0; repeat { y += 2 } while y > 10
            }
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [3, 4, 5, 6])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func leavesUnprovenUpdatesExitsPossibleObserversAndWrappingAlone() throws {
        let config = try #require(makeConfig(nil, "loop_counter_direction"))
        let code = """
            func f() {
                var i = 0; while i < 4 { if i == -2 { break }; i -= 1 }
                var j = 0; while j < 4 { j += 3; j -= 1 }
                var k = 0; while k < 4 { k &-= 1 }
                var m = 10; while m < 0 { m -= 1 }
                var n = 0; n = 5; while n < 4 { n -= 1 }
                var x = 0 { didSet { print(x) } }; while x < 2 { x -= 1 }
                var z = 0; while z < 5 { z += 0 }
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomPrintingWithControlEffects() throws {
        let config = try #require(makeConfig(nil, "loop_counter_direction"))
        let code = """
            func print(_ n: Int) { if n < 0 { fatalError() } }
            func f() { var n = 0; while n < 3 { print(n); n -= 2 } }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
