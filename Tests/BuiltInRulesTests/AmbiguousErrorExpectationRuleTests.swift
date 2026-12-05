#if os(macOS)
import Foundation
import SourceKittenFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

struct AmbiguousErrorExpectationRuleTests {
    @Test(.sourceKitRequestsWithoutRule)
    func xctestErrorHandlerCanIdentifyTheFailure() throws {
        let source = """
            import XCTest
            func prepare() throws -> Int { 1 }
            func use(_ value: Int) throws {}
            func test() {
                XCTAssertThrowsError(try use(prepare()))
                XCTAssertThrowsError(try use(prepare())) { error in print(error) }
            }
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url))
        let sdk = URL(fileURLWithPath: sdkPath())
        let developer = sdk.deletingLastPathComponent().deletingLastPathComponent()
        let arguments = [
            "-sdk",
            sdk.filepath,
            "-F",
            developer.appendingPathComponent("Library/Frameworks").filepath,
            "-I",
            developer.appendingPathComponent("usr/lib").filepath,
            url.filepath,
        ]
        let violations = AmbiguousErrorExpectationRule().validate(file: file, compilerArguments: arguments)
        #expect(violations.map(\.location.line) == [5])
    }
}
#endif
