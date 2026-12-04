import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SwiftLintFileSourcePathRuleTests {
    @Test
    func preservesAnAbsentSourceURL() throws {
        let path = URL.cwd.appending(path: "Example.swift")
        try "let value = 1".write(to: path, atomically: true, encoding: .utf8)
        let disk = try #require(SwiftLintFile(path: path))
        let memory = SwiftLintFile(contents: disk.contents)
        for file in [disk, memory] {
            #expect(Location(file: file, position: AbsolutePosition(utf8Offset: 0)).file == file.path)
            #expect(Location(file: file, byteOffset: ByteCount(2)).file == file.path)
            #expect(Location(file: file, characterOffset: 3).file == file.path)
        }
        #expect(disk.path == path)
        #expect(memory.path == nil)
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesReadingAPositionFromReadingItsFile() throws {
        let path = URL.cwd.appending(path: "API.swift")
        let source = """
            struct SwiftLintFile { let path: String? }
            struct Location {
                let file: String?
                let line: Int
                init(file: SwiftLintFile, characterOffset: Int) { self.file = file.path; line = characterOffset }
            }
            func inspect(_ input: SwiftLintFile) {
                _ = Location(file: input, characterOffset: 1).file
                _ = Location(file: input, characterOffset: 1).line
                _ = input.path
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let arguments = [path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let rule = SwiftLintFileSourcePathRule()
        #expect(rule.validate(file: file, compilerArguments: arguments + ["-module-name", "SwiftLintCore"])
            .compactMap(\.location.line) == [8])
        #expect(rule.validate(file: file, compilerArguments: arguments + ["-module-name", "Other"]).isEmpty)
    }
}
