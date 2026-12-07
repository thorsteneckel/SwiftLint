import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing
#if SWIFT_PACKAGE && os(macOS)
import CryptoSwift
#endif

@testable import SwiftLintBuiltInRules

/// Uses the SwiftPM test dependency, or explicit flags for a separately built module.
@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct RedundantCryptoSwiftDigestIntegrationTests {  // swiftlint:disable:this type_name
    #if os(macOS)
    private var fixtureSource: String {
        """
            import CryptoSwift
            func digest(_ text: String) -> String {
                text.bytes.sha256().toHexString()
            }
            func unicode() -> String { "Grüße".bytes.sha256().toHexString() }
            func empty() -> String { "".bytes.sha256().toHexString() }
            func transformed(_ text: String) -> String { text.bytes.reversed().map { $0 }.sha256().toHexString() }
            func array(_ bytes: [UInt8]) -> String { bytes.sha256().toHexString() }
            """
    }

    #if SWIFT_PACKAGE
    @Test(.temporaryDirectory)
    #else
    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_CRYPTOSWIFT_SWIFTC_ARGS"] != nil))
    #endif
    func checksRealOverloadsAndShadowedRewrite() throws {
        let moduleArguments = try cryptoSwiftModuleArguments()
        let directory = URL.cwd
        let path = directory.appending(path: "DigestFixture.swift")
        let sibling = directory.appending(path: "Sibling.swift")
        let source = fixtureSource
        try source.write(to: path, atomically: true, encoding: .utf8)
        try "func otherSource() {}".write(to: sibling, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "DigestFixture",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            path.path,
            sibling.path,
        ]
        try typecheck(arguments)
        func cursor(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
        }
        let bytes = try cursor("bytes.sha256()")
        let digest = try cursor("sha256().toHexString()")
        let hex = try cursor("toHexString()")
        for (symbol, expected) in [(bytes, "bytes"), (digest, "sha256()"), (hex, "toHexString()")] {
            #expect(symbol["key.modulename"] as? String == "CryptoSwift")
            #expect(symbol["key.name"] as? String == expected)
            #expect((symbol["key.usr"] as? String)?.contains("11CryptoSwift") == true)
        }
        let marker = try #require(source.range(of: ".bytes.sha256().toHexString()"))
        let targetOffset = source[..<marker.lowerBound].utf8.count + 1
        let rewritten = source.replacingOccurrences(of: ".bytes.sha256().toHexString()", with: ".sha256()")
        let resolvedReplacement = path.withSafelyTypeCheckedBuffer(
            contents: rewritten, compilerArguments: arguments
        ) { virtual, inputs in
            guard let target = try? Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: ByteCount(targetOffset), arguments: inputs
            ).sendIfNotDisabled(), let usr = target["key.usr"] as? String else { return false }
            return (target["key.modulename"] as? String) == "CryptoSwift" &&
                (target["key.name"] as? String) == "sha256()" && usr.contains("SS11CryptoSwiftE")
        }
        #expect(resolvedReplacement)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let findings = RedundantCryptoSwiftDigestRule().validate(file: file, compilerArguments: arguments)
        #expect(findings.map(\.location.line) == [3, 5, 6])

        try checkShadowAndAmbiguousInputs(
            path: path, moduleArguments: moduleArguments, rewritten: rewritten, targetOffset: targetOffset
        )
    }

    private func checkShadowAndAmbiguousInputs(
        path: URL, moduleArguments: [String], rewritten: String, targetOffset: Int
    ) throws {
        let directory = URL.cwd
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let shadowPath = directory.appending(path: "Shadow.swift")
        try "extension String { func sha256() -> String { \"shadow\" } }"
            .write(to: shadowPath, atomically: true, encoding: .utf8)
        let shadowArguments = moduleArguments + [
            "-module-name",
            "DigestFixture",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            path.path,
            shadowPath.path,
        ]
        try typecheck(shadowArguments)
        let resolvedShadow = path.withSafelyTypeCheckedBuffer(
            contents: rewritten, compilerArguments: shadowArguments
        ) { virtual, inputs in
            guard let target = try? Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: ByteCount(targetOffset), arguments: inputs
            ).sendIfNotDisabled() else { return false }
            return (target["key.modulename"] as? String) == "DigestFixture"
        }
        #expect(resolvedShadow)
        #expect(RedundantCryptoSwiftDigestRule().validate(file: file, compilerArguments: shadowArguments).isEmpty)

        let sameNameDirectory = directory.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sameNameDirectory, withIntermediateDirectories: true)
        let sameName = sameNameDirectory.appending(path: "DigestFixture.swift")
        try "func otherSource() {}".write(to: sameName, atomically: true, encoding: .utf8)
        let ambiguousArguments = moduleArguments + [
            "-module-name",
            "DigestFixture",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            path.path,
            sameName.path,
        ]
        #expect(!path.withSafelyTypeCheckedBuffer(
            contents: rewritten, compilerArguments: ambiguousArguments
        ) { _, _ in true })
    }

    @Test(.temporaryDirectory)
    func virtualSourceResolvesEditedSymbol() throws {
        let path = URL.cwd.appending(path: "SourceEdit.swift")
        let original = "let value = \"abc\".count\n"
        let rewritten = "let value = \"abc\".isEmpty\n"
        try original.write(to: path, atomically: true, encoding: .utf8)
        let offset = original.utf8.count - "count\n".utf8.count
        let arguments = ["-module-name", "SourceEdit", path.path]
        let originalInfo = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        ).sendIfNotDisabled()
        #expect(originalInfo["key.name"] as? String == "count")
        let resolvedEditedSymbol = path.withSafelyTypeCheckedBuffer(
            contents: rewritten, compilerArguments: arguments
        ) { virtual, inputs in
            guard let edited = try? Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: ByteCount(offset), arguments: inputs
            ).sendIfNotDisabled() else { return false }
            return (edited["key.name"] as? String) == "isEmpty"
        }
        #expect(resolvedEditedSymbol)
    }

    @Test(.temporaryDirectory)
    func rejectsAmbiguousCompilerInputs() throws {
        let path = URL.cwd.appending(path: "Same.swift")
        let source = "let value = 1\n"
        try source.write(to: path, atomically: true, encoding: .utf8)
        let sibling = URL.cwd.appending(path: "other/Same.swift")
        #expect(!path.withSafelyTypeCheckedBuffer(
            contents: source, compilerArguments: [path.path, sibling.path]
        ) { _, _ in true })
        #expect(!path.withSafelyTypeCheckedBuffer(
            contents: source, compilerArguments: [path.path, "relative.swift"]
        ) { _, _ in true })
        #expect(!path.withSafelyTypeCheckedBuffer(
            contents: source, compilerArguments: [path.path, "-filelist", "files.txt"]
        ) { _, _ in true })
        #expect(!path.withSafelyTypeCheckedBuffer(
            contents: source, compilerArguments: [path.path, "@arguments.txt"]
        ) { _, _ in true })
    }

    #if SWIFT_PACKAGE
    @Test
    func knownCryptoSwiftDigests() {
        let samples = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("Grüße", "f83e039796c6453a10f5519e39fd113901572316a1a8ea07cb525d2801dfd074"),
        ]
        for (text, expected) in samples {
            #expect(text.sha256() == expected)
            #expect(text.bytes.sha256().toHexString() == expected)
        }
    }
    #endif

    private func cryptoSwiftModuleArguments() throws -> [String] {
        if let flags = ProcessInfo.processInfo.environment["SWIFTLINT_CRYPTOSWIFT_SWIFTC_ARGS"] {
            return try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        }
        #if SWIFT_PACKAGE
        let roots = [
            Bundle(for: CryptoSwiftModuleLocator.self).bundleURL,
            URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath(),
        ]
        if let directory = Self.findModuleDirectory(roots: roots, exists: {
            FileManager.default.fileExists(atPath: $0.appending(path: "CryptoSwift.swiftmodule").path)
        }) {
            return ["-I", directory.path]
        }
        Testing.Issue.record("SwiftPM built CryptoSwift but its module directory could not be located")
        throw CocoaError(.fileNoSuchFile)
        #else
        throw CocoaError(.fileNoSuchFile)
        #endif
    }

    #if SWIFT_PACKAGE
    private static func findModuleDirectory(roots: [URL], exists: (URL) -> Bool) -> URL? {
        for root in roots {
            var directory = root
            for _ in 0..<8 {
                for candidate in [
                    directory.appending(path: "Modules-tool"),
                    directory.appending(path: "Modules"),
                    directory,
                ] where exists(candidate) {
                    return candidate
                }
                let parent = directory.deletingLastPathComponent()
                if parent == directory {
                    break
                }
                directory = parent
            }
        }
        return nil
    }

    @Test
    func findsSwiftPMModuleBesideTestBundle() {
        let root = URL(filePath: "/build/debug/SwiftLintPackageTests.xctest/Contents/MacOS/tests")
        let tool = URL(filePath: "/build/debug/Modules-tool")
        let regular = URL(filePath: "/build/debug/Modules")
        #expect(Self.findModuleDirectory(roots: [root], exists: { $0 == tool }) == tool)
        #expect(Self.findModuleDirectory(roots: [root], exists: { $0 == regular }) == regular)
        #expect(Self.findModuleDirectory(roots: [root], exists: { _ in false }) == nil)
    }
    #endif

    private func typecheck(_ arguments: [String]) throws {
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
    }
    #endif
}

#if SWIFT_PACKAGE && os(macOS)
private final class CryptoSwiftModuleLocator: NSObject {}
#endif
