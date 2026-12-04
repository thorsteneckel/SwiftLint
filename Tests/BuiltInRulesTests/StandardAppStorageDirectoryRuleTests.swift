import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StandardAppStorageDirectoryRuleTests {
    #if os(macOS)
        @Test
        func findsNamedDirectoriesOnAnAppKitDelegate() throws {
            let config = try #require(makeConfig(["severity": "error"], "standard_app_storage_directory"))
            let source = #"""
                import AppKit
                final class Delegate: NSObject, NSApplicationDelegate {
                    func applicationSupportDirectory() -> URL {
                        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
                        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support")
                    }
                    var cachesDirectory: URL {
                        get {
                            FileManager.default.homeDirectoryForCurrentUser
                                .appendingPathComponent("Library").appendingPathComponent("Caches", isDirectory: true)
                        }
                    }
                    func documentsDirectory() -> URL? {
                        guard let home = ProcessInfo.processInfo.environment["HOME"] else { return nil }
                        return URL(fileURLWithPath: home + "/Documents", isDirectory: true)
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [3, 7, 13])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func recognizesADeclaredSwiftUIApplication() throws {
            let config = try #require(makeConfig(["severity": "error"], "standard_app_storage_directory"))
            let source = #"""
                import SwiftUI
                struct ExampleApp: App {
                    var body: some Scene { WindowGroup { Text("Example") } }
                    #if os(macOS)
                    var cachesDirectory: URL {
                        URL(fileURLWithPath: NSHomeDirectory())
                            .appending(path: "Library/Caches", directoryHint: .isDirectory)
                    }
                    #endif
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line) == [5])
        }

        @Test
        func preservesCLIOverridesOtherAppsSubdirectoriesAndTypedLookups() throws {
            let config = try #require(makeConfig(["severity": "error"], "standard_app_storage_directory"))
            let source = #"""
                import AppKit
                func documentsDirectory() -> URL {
                    URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"]! + "/Documents")
                }
                final class Delegate: NSObject, NSApplicationDelegate {
                    var cachesDirectory: URL? {
                        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                    }
                    func documentsDirectory(_ home: String) -> URL {
                        URL(fileURLWithPath: home).appendingPathComponent("Documents")
                    }
                    var appSupportDirectory: URL {
                        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/OtherApp")
                    }
                    var otherLocation: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Documents") }
                    #if canImport(XCTest)
                    var documentDirectory: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Documents") }
                    #endif
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func verifiesSelectedProtocolsAndFoundationQueries() throws {
            let config = try #require(makeConfig(["severity": "error"], "standard_app_storage_directory"))
            let source = #"""
                import AppKit
                protocol App {}
                struct Local: App {
                    var documentsDirectory: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Documents") }
                }
                enum Foundation { enum FileManager {} }
                final class Delegate: NSObject, NSApplicationDelegate {
                    var documentsDirectory: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Documents") }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
