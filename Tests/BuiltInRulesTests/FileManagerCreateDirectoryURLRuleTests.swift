import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileManagerCreateDirectoryURLRuleTests {
    @Test
    func preservesRecursiveFlagsAndPermissionAttributes() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_manager_create_directory_url"))
        let source = #"""
            import Foundation
            func create(_ parents: () -> Bool, _ attrs: () -> [FileAttributeKey: Any]) throws {
                let base = FileManager.default.temporaryDirectory
                let child = base.appendingPathComponent("δ%2F")
                let fm = Foundation.FileManager()
                try fm.createDirectory(atPath: child.path, withIntermediateDirectories: false)
                try fm.createDirectory(atPath: child.path, withIntermediateDirectories: true, attributes: nil)
                try fm.createDirectory(atPath: child.path, withIntermediateDirectories: parents(), attributes: attrs())
                try? FileManager.default.createDirectory(atPath: child.path, withIntermediateDirectories: true)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [6, 7, 8, 9])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesDynamicURLsInjectedManagersAndManualDirectoryLogic() throws {
        let config = try #require(makeConfig(nil, "file_manager_create_directory_url"))
        let source = #"""
            import Foundation
            func create(_ fm: FileManager, _ arbitrary: URL, _ components: [String]) throws {
                let url = URL(fileURLWithPath: "cache")
                try fm.createDirectory(atPath: url.path, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(atPath: arbitrary.path, withIntermediateDirectories: false)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                for component in components {
                    print(component)
                    try fm.createDirectory(atPath: component, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: 0o700])
                }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func keepsAnOverloadSelectedByOmittedAttributes() throws {
        let config = try #require(makeConfig(nil, "file_manager_create_directory_url"))
        let source = #"""
            import Foundation
            extension FileManager {
                func createDirectory(at url: URL, withIntermediateDirectories flag: Bool) throws {}
            }
            func make() throws {
                let u = URL(fileURLWithPath: "cache")
                try FileManager.default.createDirectory(atPath: u.path, withIntermediateDirectories: false)
                try FileManager().createDirectory(atPath: u.path, withIntermediateDirectories: true, attributes: nil)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [8])
    }
}
#endif
