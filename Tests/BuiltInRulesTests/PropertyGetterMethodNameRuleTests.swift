import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PropertyGetterMethodNameRuleTests {
    @Test
    func distinguishesStoredReadsFromActionsAndCallableValues() throws {
        let config = try #require(makeConfig(nil, PropertyGetterMethodNameRule.identifier))
        let file = Example(code: """
            struct Entry {
                private let stored = "value"
                func getText() -> String { stored }
                fileprivate func get_name() -> String { return self.stored }
                private func getStored() -> String { stored }
                public func getPublic() -> String { stored }
                func getCount() -> Int { stored.count }
                func getOptional() -> String? { stored }
                func getReading() -> String { stored }
                func getData() -> String { print("read"); return stored }
            }
            func use(_ entry: Entry) { let read = entry.getReading; print(read()) }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }

    @Test
    func excludesProtocolWitnessesAndComputedProperties() throws {
        let config = try #require(makeConfig(nil, PropertyGetterMethodNameRule.identifier))
        let file = Example(code: """
            protocol Reader { func getText() -> String }
            struct Entry {
                var computed: String { "computed" }
                private let text: String
                func getText() -> String { text }
                func getComputed() -> String { computed }
                func getValue() -> String { self.text }
            }
            extension Entry: Reader {}
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [7])
    }

    @Test
    func respectsWitnessesAndMethodValuesInAnotherInput() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = directory.appending(path: "Entry.swift")
        let other = directory.appending(path: "Conformance.swift")
        try """
            struct Entry {
                let value = 2
                func getCount() -> Int { value }
                func getSize() -> Int { value }
                func getLength() -> Int { value }
            }
            """.write(to: model, atomically: true, encoding: .utf8)
        try """
            protocol Reader { func getCount() -> Int }
            extension Entry: Reader {}
            func use(_ entry: Entry) { let read = entry.`getLength`; print(read()) }
            """.write(to: other, atomically: true, encoding: .utf8)

        let file = try #require(SwiftLintFile(path: model))
        let arguments = [model.filepath, other.filepath, "-module-name", "Fixture", "-sdk", sdkPath()]
        let findings = PropertyGetterMethodNameRule().validate(file: file, compilerArguments: arguments)
        #expect(findings.compactMap(\.location.line) == [4])
    }
}
