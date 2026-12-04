import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS)
/// Type-checks Swift against the macOS SDK's real Net-SNMP headers without opening a network session.
enum NetSNMPFixture {
    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: sdkPath() + "/usr/include/net-snmp/session_api.h")
    }

    static func make(_ source: String) throws -> (SwiftLintFile, [String]) {
        let directory = URL.cwd.appendingPathComponent("SNMPHeaders", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let module = #"module SystemSNMP [system] { header "shim.h" export * }"#
        try module.write(to: directory.appendingPathComponent("module.modulemap"), atomically: true, encoding: .utf8)
        let includes = "#include <net-snmp/net-snmp-config.h>\n#include <net-snmp/net-snmp-includes.h>\n"
        try includes.write(to: directory.appendingPathComponent("shim.h"), atomically: true, encoding: .utf8)
        let path = URL.cwd.appendingPathComponent("Monitoring.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        return (file, [path.filepath, "-module-name", "Monitoring", "-sdk", sdkPath(), "-I", directory.filepath])
    }
}
#endif
