import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CurrentHomeTildeExpansionRuleTests {
    #if os(macOS)
        @Test
        func findsOnlyTheLiteralCurrentHomeWhileKeepingTheURLPolicy() throws {
            let config = try #require(makeConfig(["severity": "error"], "current_home_tilde_expansion"))
            let source = #"""
                import Foundation
                func paths() -> [String] {
                    let literal: NSString = "~"
                    let text = "\u{007e}"
                    let local = NSString(string: text)
                    return [literal.expandingTildeInPath,
                            (text as Foundation.NSString).expandingTildeInPath,
                            local.expandingTildeInPath]
                }
                func url(_ base: URL) -> URL {
                    URL(fileURLWithPath: ("~" as NSString).expandingTildeInPath, isDirectory: false, relativeTo: base)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 7, 8, 11])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsInteractiveUserAndApplicationStoragePaths() throws {
            let config = try #require(makeConfig(["severity": "error"], "current_home_tilde_expansion"))
            let source = #"""
                import Foundation
                func paths(_ input: String, _ obj: NSString) -> [String] {
                    let suffix = "~/Documents"
                    let root = "~"
                    var changing = root
                    changing += "/maybe"
                    return [(input as NSString).expandingTildeInPath,
                            (suffix as NSString).expandingTildeInPath,
                            ("~other" as NSString).expandingTildeInPath,
                            ("\(root)/folder" as NSString).expandingTildeInPath,
                            (changing as NSString).expandingTildeInPath,
                            obj.expandingTildeInPath,
                            NSHomeDirectory(),
                            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path]
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func keepsLookalikePropertiesAndAShadowedReplacement() throws {
            let config = try #require(makeConfig(["severity": "error"], "current_home_tilde_expansion"))
            let source = #"""
                import Foundation
                struct Path { var expandingTildeInPath: String { "different" } }
                enum Foundation { static func NSHomeDirectory() -> String { "different" } }
                func paths() -> [String] {
                    [Path().expandingTildeInPath, ("~" as NSString).expandingTildeInPath]
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
