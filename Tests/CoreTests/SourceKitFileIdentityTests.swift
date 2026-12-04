import Foundation
import SwiftLintCore
import Testing

@Suite
struct SourceKitFileIdentityTests {
    @Test
    func resolvesAliasesWithoutEquatingOtherOrMissingFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("directory")
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        let file = directory.appendingPathComponent("source.swift")
        let other = directory.appendingPathComponent("other.swift")
        let fileAlias = directory.appendingPathComponent("file-alias.swift")
        let hardLink = directory.appendingPathComponent("hard-link.swift")
        try Data("let value = 1".utf8).write(to: file)
        try Data("let value = 1".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: fileAlias, withDestinationURL: file)
        try FileManager.default.linkItem(at: file, to: hardLink)
        let throughAlias = alias.appendingPathComponent("source.swift")
        #expect(file.matchesSourceKitFilePath(file.filepath))
        #expect(file.matchesSourceKitFilePath(throughAlias.filepath))
        #expect(file.matchesSourceKitFilePath(fileAlias.filepath))
        #expect(!file.matchesSourceKitFilePath(other.filepath))
        #expect(!file.matchesSourceKitFilePath(hardLink.filepath))
        #expect(!file.matchesSourceKitFilePath(nil))
        let missing = directory.appendingPathComponent("missing.swift")
        #expect(missing.matchesSourceKitFilePath(missing.filepath))
        #expect(!missing.matchesSourceKitFilePath(alias.appendingPathComponent("missing.swift").filepath))
    }
}
