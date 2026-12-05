#if canImport(Darwin)
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct CooperativeDescriptorWaitRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesAProbeFromKnownBlockingTimeouts() throws {
        let path = URL.cwd.appending(path: "Descriptors.swift")
        let code = """
            import Darwin
            @MainActor func read() {
                _ = poll(nil, 0, 0)
                _ = poll(nil, 0, -1)
                var timeout = timeval(tv_sec: 0, tv_usec: 1)
                _ = select(0, nil, nil, nil, &timeout)
                _ = select(0, nil, nil, nil, &timeout)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = CooperativeDescriptorWaitRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4, 6])
    }
}
#endif
