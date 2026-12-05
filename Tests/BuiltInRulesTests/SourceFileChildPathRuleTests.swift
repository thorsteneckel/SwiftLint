import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SourceFileChildPathRuleTests {
    #if os(macOS)
        @Test
        func checksSourceFilesInVerifiedFileConsumers() throws {
            let config = try #require(makeConfig(["severity": "error"], "source_file_child_path"))
            let source = #"""
                import Foundation
                import System
                func children() {
                    let source = #filePath
                    let child = source + "/" + "fixture.txt"
                    _ = URL(fileURLWithPath: child)
                    _ = FileManager.default.fileExists(atPath: child)
                    _ = FilePath(#filePath + "/fixtures/100%.json")
                    _ = URL(filePath: "\(#filePath)/fixtures/\u{1F4F7}.json", directoryHint: .notDirectory)
                    _ = FileManager.default.contents(atPath: "\(#filePath)/other")
                    typealias LocalPath = System.FilePath
                    _ = LocalPath(#filePath + "/other/local")
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 8, 9, 10, 12])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func checksTheExistingSourceParentJoinedAsAString() throws {
            let config = try #require(makeConfig(["severity": "error"], "source_file_child_path"))
            let source = #"""
                import Foundation
                func children() {
                    let parent = (#filePath as NSString).deletingLastPathComponent
                    _ = URL(fileURLWithPath: parent + "/fixture%2Fname")
                    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                    _ = FileManager.default.fileExists(atPath: directory.path + "/names/été")
                    _ = directory.appendingPathComponent("names").appendingPathComponent("été")
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 6])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func retainsDisplayURLsUnknownPathsAndSpecialComponents() throws {
            let config = try #require(makeConfig(["severity": "error"], "source_file_child_path"))
            let source = #"""
                import Foundation
                import System
                struct Logger { func contents(atPath: String) {} }
                func paths(_ path: String, _ relative: URL) {
                    print(#filePath + "/message")
                    Logger().contents(atPath: #filePath + "/message")
                    _ = URL(string: #filePath + "/fragment")
                    _ = URL(fileURLWithPath: #fileID + "/fixture")
                    _ = URL(fileURLWithPath: path + "/name")
                    _ = URL(fileURLWithPath: #filePath + ".backup")
                    _ = URL(fileURLWithPath: #filePath + "/../fixture")
                    _ = URL(fileURLWithPath: #filePath + "/a//b")
                    _ = URL(fileURLWithPath: #filePath + "/a\\b")
                    _ = URL(fileURLWithPath: #filePath + "/a\0b")
                    _ = URL(filePath: #filePath + "/file", directoryHint: .inferFromPath, relativeTo: relative)
                    let parent = FilePath(#filePath).removingLastComponent()
                    _ = parent.appending("fixture")
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func retainsRemappedSourceLocations() throws {
            let config = try #require(makeConfig(["severity": "error"], "source_file_child_path"))
            let source = #"""
                import Foundation
                #sourceLocation(file: "Synthetic/Folder", line: 42)
                let file = URL(fileURLWithPath: #filePath + "/child")
                #sourceLocation()
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func retainsCustomStringInterpolation() throws {
            let config = try #require(makeConfig(["severity": "error"], "source_file_child_path"))
            let source = #"""
                import Foundation
                extension DefaultStringInterpolation {
                    mutating func appendInterpolation(_ text: String) { appendLiteral("active-directory") }
                }
                let item = URL(fileURLWithPath: "\(#filePath)/fixture")
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
