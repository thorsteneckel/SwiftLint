import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TypedPathComponentAppendRuleTests {
    #if os(macOS)
        @Test
        func appendsToTheTypedBaseAndPreservesTheConsumer() throws {
            let config = try #require(makeConfig(["severity": "error"], "typed_path_component_append"))
            let source = #"""
                import Foundation
                import System
                func paths() {
                    let root = URL(fileURLWithPath: "/tmp/example", isDirectory: true)
                    let folder = FilePath("/tmp/example")
                    let name = "a%2Fb + 🦊"
                    _ = URL(fileURLWithPath: root.path + "/" + name, isDirectory: false)
                    _ = Foundation.URL(filePath: root.path + "/log", directoryHint: .isDirectory)
                    _ = URL(filePath: [root.path, name].joined(separator: "/"))
                    _ = URL(fileURLWithPath: (root.path as NSString).appendingPathComponent(name))
                    _ = root.path + "/" + name
                    _ = FilePath(folder.string + "/" + name)
                    _ = (folder.string as NSString).appendingPathComponent("meta")
                    _ = [folder.string, "next"].joined(separator: "/")
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == Array(7...14))
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("appending(component:") })
            #expect(results.contains { $0.reason.contains("isDirectory: false).path") })
        }

        @Test
        func preservesPathSyntaxEncodingAndFilesystemSemantics() throws {
            let config = try #require(makeConfig(nil, "typed_path_component_append"))
            let source = #"""
                import Foundation
                import System
                func paths(_ dynamic: String, _ arbitrary: URL, _ bytes: FilePath) {
                    let local = FilePath("/tmp")
                    let root = URL(fileURLWithPath: "/", isDirectory: true)
                    _ = local.string + "/" + dynamic
                    _ = local.string + "/" + "/absolute"
                    _ = local.string + "/" + "../else"
                    _ = local.string + "/" + "."
                    _ = local.string + "/" + "Group/second"
                    _ = local.string + "/" + "C:\\Root"
                    _ = root.path + "/log"
                    _ = arbitrary.path + "/log"
                    _ = FilePath(bytes.string + "/log")
                    let relative = URL(fileURLWithPath: "relative")
                    _ = URL(fileURLWithPath: relative.path + "/file")
                    let remote = URL(string: "https://example.test/a%2Fb")!
                    _ = URL(fileURLWithPath: remote.path + "/file")
                    _ = URL(filePath: root.path + "/entry", directoryHint: .checkFileSystem)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesCustomOperationsAndEvaluatedURLMetatypes() throws {
            let config = try #require(makeConfig(nil, "typed_path_component_append"))
            let source = #"""
                import Foundation
                import System
                struct Other { var path: String }
                extension FilePath {
                    func appending(_ text: String) -> Self { print(text); return self }
                }
                extension URL {
                    func appendingPathComponent(_ text: String, isDirectory: Bool) -> Self { print(text); return self }
                }
                func factory() -> URL.Type { print("effect"); return URL.self }
                func paths(_ other: Other) {
                    let root = URL(fileURLWithPath: "/tmp", isDirectory: true)
                    _ = other.path + "/entry"
                    let path = FilePath("/tmp")
                    _ = FilePath(path.string + "/entry")
                    _ = URL(fileURLWithPath: root.path + "/entry", isDirectory: false)
                    _ = factory().init(fileURLWithPath: root.path + "/entry", isDirectory: true)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
