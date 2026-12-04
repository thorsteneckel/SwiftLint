import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocumentReplacementPolicyRuleTests {
    #if os(macOS)
        @Test
        func checksOnlyImplicitReplacementPolicies() throws {
            let config = try #require(makeConfig(["severity": "error"], "document_replacement_policy"))
            let source = #"""
                import Foundation
                func replace(_ fm: FileManager, _ old: URL, with new: URL) throws {
                    _ = try fm.replaceItemAt(old, withItemAt: new)
                    _ = try fm.replaceItemAt(old, withItemAt: new, backupItemName: "before")
                    _ = try fm.replaceItemAt(old, withItemAt: new, options: .usingNewMetadataOnly)
                    _ = try fm.replaceItemAt(old, withItemAt: new, backupItemName: nil, options: [])
                    _ = try fm.replaceItemAt(old, withItemAt: new, backupItemName: "before",
                                             options: [.usingNewMetadataOnly, .withoutDeletingBackupItem])
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [3, 4, 5])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("backupItemName and options") })
        }

        @Test
        func reviewsAdjacentOperationsOnlyForAnExplicitlyCoordinatedReplacement() throws {
            let config = try #require(makeConfig(nil, "document_replacement_policy"))
            let source = #"""
                import Foundation
                func replace(_ old: URL, _ new: URL) {
                    var error: NSError?
                    let coordinator = NSFileCoordinator()
                    let fm = FileManager.default
                    coordinator.coordinate(writingItemAt: old, options: .forReplacing, error: &error) { document in
                        do {
                            try fm.removeItem(at: document)
                            try fm.moveItem(at: new, to: document)
                        } catch { print(error) }
                    }
                    coordinator.coordinate(writingItemAt: old, options: .forMoving, error: &error) { document in
                        do {
                            try fm.removeItem(at: document)
                            try fm.moveItem(at: new, to: document)
                        } catch { print(error) }
                    }
                    coordinator.coordinate(writingItemAt: old, options: .forReplacing, error: &error) { document in
                        do {
                            try? fm.removeItem(at: document)
                            try fm.moveItem(at: new, to: document)
                        } catch { print(error) }
                    }
                    coordinator.coordinate(writingItemAt: old, options: .forReplacing, error: &error) { document in
                        var incoming: URL { document.appendingPathExtension("backup") }
                        do {
                            try fm.removeItem(at: document)
                            try fm.moveItem(at: incoming, to: document)
                        } catch { print(error) }
                    }
                    coordinator.coordinate(writingItemAt: old, options: .forReplacing, error: &error) { document in
                        do {
                            try fm.removeItem(at: document)
                            try fm.moveItem(at: new.appendingPathExtension("prepared"), to: document)
                        } catch { print(error) }
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line) == [8])
            #expect(results.contains { $0.reason.contains("failure behavior") })
        }

        @Test
        func skipsAnExplicitDefaultThatWouldSelectAnotherOverload() throws {
            let config = try #require(makeConfig(nil, "document_replacement_policy"))
            let source = #"""
                import Foundation
                extension FileManager {
                    func replaceItemAt(
                        _ target: URL, withItemAt replacement: URL, backupItemName: String?, options: [String]
                    ) throws -> URL? { target }
                }
                func replace(_ target: URL, _ replacement: URL) throws {
                    _ = try FileManager.default.replaceItemAt(target, withItemAt: replacement)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesFirstWritesPOSIXOperationsAndCustomPolicies() throws {
            let config = try #require(makeConfig(nil, "document_replacement_policy"))
            let source = #"""
                import Darwin
                import Foundation
                struct Manager {
                    func replaceItemAt(_ a: URL, withItemAt b: URL) throws -> URL? { a }
                }
                func write(_ old: URL, _ new: URL, _ fm: FileManager) throws {
                    _ = try Manager().replaceItemAt(old, withItemAt: new)
                    if !fm.fileExists(atPath: old.path) { try fm.moveItem(at: new, to: old) }
                    _ = Darwin.rename(new.path, old.path)
                    try fm.removeItem(at: old)
                    try fm.moveItem(at: new, to: old)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
