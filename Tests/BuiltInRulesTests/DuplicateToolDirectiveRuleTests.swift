import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateToolDirectiveRuleTests {
    @Test(.temporaryDirectory, arguments: ["Package.swift", "Package@swift-6.swift", "Package@swift-5.9.swift"])
    func reportsOnlyCopiesOfTheInitialManifestHeader(filename: String) throws {
        let header = "// swift-tools-version: 6.0"
        let source = [header, header, header, "import PackageDescription", header].joined(separator: "\r\n")
        let locations = try lint(source, filename: filename).map(\.location)
        #expect(locations.map(\.line) == [2, 3])
        #expect(locations.map(\.character) == [4, 4])
    }

    @Test(.temporaryDirectory)
    func preservesDifferentOrMisplacedVersions() throws {
        let header = "// swift-tools-version: 6.0\n"
        #expect(try lint(header + header, filename: "Source.swift").isEmpty)
        #expect(try lint(header + "// swift-tools-version: 5.9", filename: "Package.swift").isEmpty)
        #expect(try lint("\n" + header + header, filename: "Package.swift").isEmpty)
    }

    @Test(arguments: ["\n", "\r\n"])
    func detectsRepeatedCommandsWithPhysicalLineEndings(newline: String) {
        let source = ["// swiftlint:disable force_cast", "// swiftlint:disable force_cast"].joined(separator: newline)
        let result = DuplicateToolDirectiveRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line) == [2])
        #expect(result.compactMap(\.location.character) == [4])
    }

    @Test
    func ignoresLineModifiersAndDifferentCommandText() {
        for modifier in ["this", "next", "previous"] {
            let line = "// swiftlint:disable:\(modifier) force_cast\n"
            #expect(DuplicateToolDirectiveRule().validate(file: SwiftLintFile(contents: line + line)).isEmpty)
        }
        let source = "// swiftlint:disable force_cast\n// swiftlint:disable force_try"
        #expect(DuplicateToolDirectiveRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    private func lint(_ source: String, filename: String) throws -> [StyleViolation] {
        let path = URL.cwd.appending(path: filename, directoryHint: .notDirectory)
        try source.write(to: path, atomically: true, encoding: .utf8)
        return DuplicateToolDirectiveRule().validate(file: try #require(SwiftLintFile(path: path, isTestFile: true)))
    }
}
