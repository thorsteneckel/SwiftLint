import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct LexicalDotPathComponentRuleTests {
    @Test
    func findsExplicitDotComponentsOnlyInLexicalNormalization() throws {
        let config = try #require(makeConfig(["severity": "error"], "lexical_dot_path_component"))
        let source = #"""
            import System
            let anchored = System.FilePath("/tmp/work")
            let alias = anchored
            let a = alias.appending(".").lexicallyNormalized()
            let b = anchored.appending("./photos/./子").lexicallyNormalized()
            let c = FilePath("/tmp/./folder/./file").lexicallyNormalized()
            let d = FilePath("/.").lexicallyNormalized()
            let e = FilePath("/tmp/.hidden").lexicallyNormalized()
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 7])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func retainsRawPathsParentComponentsAndUnknownAnchors() throws {
        let config = try #require(makeConfig(nil, "lexical_dot_path_component"))
        let source = #"""
            import Foundation
            import System
            func build(_ dynamic: FilePath, _ text: String) {
                let root = FilePath("/tmp/root")
                _ = root.appending(".")
                _ = FilePath(".").lexicallyNormalized()
                _ = FilePath("relative/./file").lexicallyNormalized()
                _ = FilePath("/root/.././file").lexicallyNormalized()
                _ = FilePath("/root/..").appending(".").lexicallyNormalized()
                _ = root.appending("../.").lexicallyNormalized()
                _ = root.appending("/./absolute").lexicallyNormalized()
                _ = dynamic.appending(".").lexicallyNormalized()
                _ = root.appending(text).lexicallyNormalized()
                _ = URL(fileURLWithPath: ".").resolvingSymlinksInPath()
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func keepsCustomPathImplementations() throws {
        let config = try #require(makeConfig(nil, "lexical_dot_path_component"))
        let source = #"""
            struct FilePath {
                init(_ name: String) {}
                func appending(_ value: String) -> Self { self }
                func lexicallyNormalized() -> Self { self }
            }
            let root = FilePath("/tmp/./data")
            let result = root.appending(".").lexicallyNormalized()
            let value = FilePath("/a/./b").lexicallyNormalized()
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
