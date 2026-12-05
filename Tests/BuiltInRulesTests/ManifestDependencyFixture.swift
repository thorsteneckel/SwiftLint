import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS) || os(Linux)
/// Uses the active toolchain's PackageDescription module to type-check a manifest fixture.
func manifestDependencyFixture(_ source: String, name: String = "Package.swift") throws -> (SwiftLintFile, [String]) {
    let path = URL.cwd.appending(path: name, directoryHint: .notDirectory)
    try source.write(to: path, atomically: true, encoding: .utf8)
    let file = try #require(SwiftLintFile(path: path, isTestFile: true))
    let compiler = Process()
    let output = Pipe()
    compiler.executableURL = URL(filePath: "/usr/bin/env", directoryHint: .notDirectory)
    compiler.arguments = ["swiftc", "-print-target-info"]
    compiler.standardOutput = output
    try compiler.run()
    let info = try JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile())
    compiler.waitUntilExit()
    try #require(compiler.terminationStatus == 0)
    let paths = try #require((info as? [String: Any])?["paths"] as? [String: Any])
    let resource = try #require(paths["runtimeResourcePath"] as? String)
    var arguments = [
        path.filepath,
        "-module-name",
        "main",
        "-I",
        resource + "/pm/ManifestAPI",
        "-package-description-version",
        "6.0.0",
    ]
    let sdk = sdkPath()
    if !sdk.isEmpty {
        arguments.append(contentsOf: ["-sdk", sdk])
    }
    return (file, arguments)
}
#endif
