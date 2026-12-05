import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SIMDClampRuleTests {
    @Test
    func checksEquivalentSDKOperationsIncludingTypeAliases() throws {
        let config = try #require(makeConfig(["severity": "error"], "simd_clamp"))
        let source = #"""
            typealias Pixel = SIMD4<UInt8>
            func pixel(_ value: Pixel, _ low: Pixel, _ high: Pixel) -> (Pixel, Pixel) {
                let vålue = value
                _ = pointwiseMin(high, pointwiseMax(vålue, low))
                _ = pointwiseMin(pointwiseMax(low, vålue), high)
                return (Swift.pointwiseMin(high, Swift.pointwiseMax(low, vålue)),
                        pointwiseMin(pointwiseMax(vålue, low), high))
            }
            func floating(_ x: SIMD3<Float>, _ low: SIMD3<Float>, _ high: SIMD3<Float>) -> SIMD3<Float> {
                pointwiseMin(high, pointwiseMax(low, x))
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [4, 5, 6, 7, 10])
        #expect(findings.allSatisfy { $0.severity == .error })
        #expect(findings.contains { $0.reason.contains("vålue.clamped(lowerBound: low, upperBound: high)") })
    }

    @Test
    func preservesOperandOrderEffectsFloatingSpecialsAndCrossedBounds() throws {
        let config = try #require(makeConfig(nil, "simd_clamp"))
        let source = #"""
            func floating(_ x: SIMD4<Double>, _ low: SIMD4<Double>, _ high: SIMD4<Double>) {
                _ = pointwiseMin(pointwiseMax(x, low), high)
                _ = pointwiseMin(high, pointwiseMax(x, low))
                _ = pointwiseMin(pointwiseMax(low, x), high)
                _ = pointwiseMax(low, pointwiseMin(high, x))
            }
            func effect(_ x: inout SIMD2<Int>, _ next: () -> SIMD2<Int>, _ upper: SIMD2<Int>) {
                let lower = upper
                _ = pointwiseMin(upper, pointwiseMax(lower, x))
                _ = pointwiseMin(upper, pointwiseMax(lower, next()))
                var mutable = lower
                mutable[0] = 4
                _ = pointwiseMin(upper, pointwiseMax(mutable, lower))
                var computed: SIMD2<Int> { next() }
                _ = pointwiseMin(computed, pointwiseMax(lower, upper))
                _ = pointwiseMax(lower, pointwiseMin(upper, lower))
                _ = pointwiseMin(upper, pointwiseMax(upper, upper))
                _ = lower.clamped(lowerBound: lower, upperBound: upper)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomFunctionsAndMoreSpecificClampedOverloads() throws {
        let config = try #require(makeConfig(nil, "simd_clamp"))
        let source = #"""
            typealias V = SIMD2<Int>
            func pointwiseMin(_ x: V, _ y: V) -> V { x }
            func pointwiseMax(_ x: V, _ y: V) -> V { y }
            extension SIMD2 where Scalar == Int {
                func clamped(lowerBound: Self, upperBound: Self) -> Self { upperBound }
            }
            func test(_ x: V, _ low: V, _ high: V) {
                _ = pointwiseMin(high, Swift.pointwiseMax(low, x))
                _ = Swift.pointwiseMin(high, pointwiseMax(low, x))
                _ = Swift.pointwiseMin(high, Swift.pointwiseMax(low, x))
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
