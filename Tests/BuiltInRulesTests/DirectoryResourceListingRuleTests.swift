import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectoryResourceListingRuleTests {
    #if os(macOS)
        @Test
        func preservesOrderedOrUnorderedResultsAndExplicitlyWarmedKeys() throws {
            let config = try #require(makeConfig(["severity": "error"], "directory_resource_listing"))
            let source = #"""
                import Foundation
                func paths() {
                    let source = URL(fileURLWithPath: "/tmp/example", isDirectory: true)
                    let root = source.resolvingSymlinksInPath()
                    let fm = FileManager.default
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted().map { root.appendingPathComponent($0) }
                    _ = try? Set(fm.contentsOfDirectory(atPath: root.path).map { root.appendingPathComponent($0) })
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted().map { name -> URL in
                        let child = root.appendingPathComponent(name)
                        _ = try? child.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                        return child
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 7, 8])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("[.fileSizeKey, .isDirectoryKey]") })
            #expect(results.contains { $0.reason.contains("request [] and keep the surrounding Set") })
        }

        @Test
        func preservesErrorsSymlinkRootsRawOrderRecursionAndFilenames() throws {
            let config = try #require(makeConfig(nil, "directory_resource_listing"))
            let source = #"""
                import Foundation
                func paths(_ url: URL) throws {
                    let raw = URL(fileURLWithPath: "/tmp/example")
                    let root = raw.resolvingSymlinksInPath()
                    let fm = FileManager.default
                    _ = try fm.contentsOfDirectory(atPath: root.path).sorted().map { root.appendingPathComponent($0) }
                    _ = try? fm.contentsOfDirectory(atPath: raw.path).sorted().map { raw.appendingPathComponent($0) }
                    _ = try? fm.contentsOfDirectory(atPath: url.path).sorted().map { url.appendingPathComponent($0) }
                    _ = try? fm.contentsOfDirectory(atPath: root.path).map { root.appendingPathComponent($0) }
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted()
                    _ = try? fm.subpathsOfDirectory(atPath: root.path).sorted().map { root.appendingPathComponent($0) }
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted().map { name -> URL in
                        let child = root.appendingPathComponent(name)
                        _ = try child.resourceValues(forKeys: [.fileSizeKey])
                        return child
                    }
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesCustomSortOrdersAndResourceTransformations() throws {
            let config = try #require(makeConfig(nil, "directory_resource_listing"))
            let source = #"""
                import Foundation
                func paths() {
                    let root = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
                    let other = URL(fileURLWithPath: "/another").resolvingSymlinksInPath()
                    let fm = FileManager.default
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted(by: >).map {
                        root.appendingPathComponent($0)
                    }
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted().map { other.appendingPathComponent($0) }
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted().map {
                        root.appendingPathComponent($0.lowercased())
                    }
                    _ = try? fm.contentsOfDirectory(atPath: root.path).sorted().map { name -> URL in
                        print(name)
                        return root.appendingPathComponent(name)
                    }
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
