import Foundation
import SwiftLintBase
import TestHelpers
import Testing

#if os(macOS)
/// A project-provided attestation tying the checked artifacts to one clean checkout.
struct CuckooFixtureProvenance: Decodable {
    let sourceDirectory: String
    let sourceCommit: String
    let generatorVersion: String
    let generatorSHA256: String
    let runtimeModule: String
    let runtimeSHA256: String

    func matches(commit: String, version: String, generatorHash: String, runtimeHash: String) -> Bool {
        !sourceCommit.isEmpty && !generatorVersion.isEmpty &&
            sourceCommit == commit && generatorVersion == version &&
            generatorSHA256 == generatorHash && runtimeSHA256 == runtimeHash &&
            generatorHash.count == 64 && runtimeHash.count == 64
    }
}

private func toolOutput(_ executable: String, arguments: [String]) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0, let result = String(data: data, encoding: .utf8) else {
        throw CocoaError(.fileReadUnknown)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func sha256(_ path: String) throws -> String {
    let output = try toolOutput("/usr/bin/shasum", arguments: ["-a", "256", path])
    guard let hash = output.split(separator: " ").first, hash.count == 64 else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return String(hash)
}

private func selectedCuckooModule(_ arguments: [String]) -> Set<String>? {
    var found = Set<String>()
    var index = 0
    while index < arguments.count {
        let argument = arguments[index]
        if argument.hasPrefix("@") {
            return nil
        }
        if argument == "-I" || argument == "-F" {
            guard index + 1 < arguments.count else { return nil }
            let directory = arguments[index + 1]
            guard directory.hasPrefix("/") else { return nil }
            let name = argument == "-I" ? "Cuckoo.swiftmodule" : "Cuckoo.framework/Modules/Cuckoo.swiftmodule"
            let path = URL(fileURLWithPath: directory).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: path.path) {
                found.insert(path.standardizedFileURL.path)
            }
            index += 2
        } else {
            // Concatenated search flags and response files are deliberately not inferred.
            if argument.hasPrefix("-I") || argument.hasPrefix("-F") {
                return nil
            }
            index += 1
        }
    }
    return found
}

/// Accept only one architecture-specific binary and no interface fallback in a module directory.
private func selectedModuleFile(_ module: String, arguments: [String]) -> String? {
    var directory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: module, isDirectory: &directory) else { return nil }
    if !directory.boolValue {
        let parent = URL(fileURLWithPath: module).deletingLastPathComponent()
        guard !FileManager.default.fileExists(atPath: parent.appending(path: "Cuckoo.swiftinterface").path),
              !FileManager.default.fileExists(atPath: parent.appending(path: "Cuckoo.private.swiftinterface").path)
        else { return nil }
        return URL(fileURLWithPath: module).resolvingSymlinksInPath().path
    }
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: module),
          !entries.contains(where: { $0.hasSuffix(".swiftinterface") }),
          let targetIndex = arguments.firstIndex(of: "-target"), targetIndex + 1 < arguments.count,
          arguments.filter({ $0 == "-target" }).count == 1,
          let architecture = arguments[targetIndex + 1].split(separator: "-").first else { return nil }
    let binaries = entries.filter { $0.hasSuffix(".swiftmodule") }
    guard binaries.count == 1, let binary = binaries.first,
          binary == "\(architecture).swiftmodule" || binary.hasPrefix("\(architecture)-") else { return nil }
    let file = URL(fileURLWithPath: module).appendingPathComponent(binary).resolvingSymlinksInPath()
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
        return nil
    }
    return file.path
}

private func checkoutIsClean(_ directory: String) throws -> Bool {
    try toolOutput("/usr/bin/git", arguments: ["-C", directory, "status", "--porcelain", "--untracked-files=normal"])
        .isEmpty
}

func verifyProvenance(
    _ manifest: CuckooFixtureProvenance, generator: String, compilerArguments: [String]
) throws {
    guard manifest.sourceDirectory.hasPrefix("/"), manifest.runtimeModule.hasPrefix("/"),
          generator.hasPrefix("/"), manifest.sourceCommit.count == 40 else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let runtime = URL(fileURLWithPath: manifest.runtimeModule).standardizedFileURL.resolvingSymlinksInPath()
    let bundle = runtime.deletingLastPathComponent().lastPathComponent == "Cuckoo.swiftmodule"
        ? runtime.deletingLastPathComponent() : runtime
    guard let selected = selectedCuckooModule(compilerArguments), selected.count == 1,
          let searchPath = selected.first,
          URL(fileURLWithPath: searchPath).resolvingSymlinksInPath().path == bundle.path,
          selectedModuleFile(searchPath, arguments: compilerArguments) == runtime.path else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let commit = try toolOutput("/usr/bin/git", arguments: ["-C", manifest.sourceDirectory, "rev-parse", "HEAD"])
    let clean = try checkoutIsClean(manifest.sourceDirectory)
    let version = try toolOutput(generator, arguments: ["--version"])
    let versionPath = URL(fileURLWithPath: manifest.sourceDirectory)
        .appendingPathComponent("Generator/Sources/CLI/Version.swift")
    let sourceVersion = try String(contentsOf: versionPath, encoding: .utf8)
    guard clean, sourceVersion == "let version = \"\(version)\"\n",
          manifest.matches(commit: commit, version: version, generatorHash: try sha256(generator),
                           runtimeHash: try sha256(runtime.path)) else {
        throw CocoaError(.fileReadCorruptFile)
    }
}

@Suite
struct CuckooFixtureProvenanceTests {
    @Test(.temporaryDirectory)
    func rejectsMultiarchAndInterfaceFallback() throws {
        let bundle = URL.cwd.appending(path: "Cuckoo.swiftmodule", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let arm = bundle.appending(path: "arm64-apple-macos.swiftmodule")
        try Data("arm".utf8).write(to: arm)
        let arguments = ["-target", "arm64-apple-macosx14.0"]
        #expect(selectedModuleFile(bundle.path, arguments: arguments) == arm.path)
        #expect(selectedModuleFile(bundle.path, arguments: ["-target", "x86_64-apple-macosx14.0"]) == nil)
        #expect(selectedModuleFile(bundle.path, arguments: []) == nil)
        let other = bundle.appending(path: "x86_64-apple-macos.swiftmodule")
        try Data("other".utf8).write(to: other)
        #expect(selectedModuleFile(bundle.path, arguments: arguments) == nil)
    }

    @Test(.temporaryDirectory)
    func rejectsInterfaceAndRecognizesFrameworkModulePath() throws {
        let framework = URL.cwd.appending(
            path: "Cuckoo.framework/Modules/Cuckoo.swiftmodule", directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        let module = framework.appending(path: "arm64-apple-macos.swiftmodule")
        try Data("binary".utf8).write(to: module)
        let arguments = ["-F", URL.cwd.path, "-target", "arm64-apple-macosx14.0"]
        #expect(selectedCuckooModule(arguments) == [framework.standardizedFileURL.path])
        #expect(selectedModuleFile(framework.path, arguments: arguments) == module.path)
        try Data("interface".utf8).write(to: framework.appending(path: "arm64-apple-macos.swiftinterface"))
        #expect(selectedModuleFile(framework.path, arguments: arguments) == nil)
        #expect(selectedCuckooModule(["-F", URL.cwd.path, "-Irelative"]) == nil)
    }

    @Test(.temporaryDirectory)
    func rejectsFlatModuleWithInterfaceFallback() throws {
        let module = URL.cwd.appending(path: "Cuckoo.swiftmodule")
        try Data("binary".utf8).write(to: module)
        #expect(selectedModuleFile(module.path, arguments: []) == module.resolvingSymlinksInPath().path)
        try Data("interface".utf8).write(to: URL.cwd.appending(path: "Cuckoo.swiftinterface"))
        #expect(selectedModuleFile(module.path, arguments: []) == nil)
    }

    @Test(.temporaryDirectory)
    func rejectsInterfaceNextToSymlinkedFlatModule() throws {
        let artifacts = URL.cwd.appending(path: "artifacts", directoryHint: .isDirectory)
        let search = URL.cwd.appending(path: "search", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: search, withIntermediateDirectories: true)
        let binary = artifacts.appending(path: "runtime.swiftmodule")
        let module = search.appending(path: "Cuckoo.swiftmodule")
        try Data("binary".utf8).write(to: binary)
        try FileManager.default.createSymbolicLink(at: module, withDestinationURL: binary)
        let selected = try #require(selectedCuckooModule(["-I", search.path])?.first)
        #expect(selected == module.path)
        #expect(selectedModuleFile(selected, arguments: []) == binary.resolvingSymlinksInPath().path)
        try Data("interface".utf8).write(to: search.appending(path: "Cuckoo.swiftinterface"))
        #expect(selectedModuleFile(selected, arguments: []) == nil)
    }

    @Test(.temporaryDirectory)
    func untrackedFilesMakeCheckoutUnclean() throws {
        let directory = URL.cwd.appending(path: "checkout", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = try toolOutput("/usr/bin/git", arguments: ["init", "-q", directory.path])
        #expect(try checkoutIsClean(directory.path))
        try "new source".write(to: directory.appending(path: "Untracked.swift"), atomically: true, encoding: .utf8)
        #expect(try !checkoutIsClean(directory.path))
    }

    @Test
    func rejectsMismatchedCommitVersionAndArtifacts() {
        let hash = String(repeating: "a", count: 64)
        let otherHash = String(repeating: "b", count: 64)
        let evidence = CuckooFixtureProvenance(sourceDirectory: "/checkout", sourceCommit: "commit",
                                               generatorVersion: "2.0.10", generatorSHA256: hash,
                                               runtimeModule: "/modules/Cuckoo.swiftmodule", runtimeSHA256: hash)
        #expect(evidence.matches(commit: "commit", version: "2.0.10", generatorHash: hash, runtimeHash: hash))
        #expect(!evidence.matches(commit: "other", version: "2.0.10", generatorHash: hash, runtimeHash: hash))
        #expect(!evidence.matches(commit: "commit", version: "2.0.9", generatorHash: hash, runtimeHash: hash))
        #expect(!evidence.matches(commit: "commit", version: "2.0.10", generatorHash: otherHash, runtimeHash: hash))
        #expect(!evidence.matches(commit: "commit", version: "2.0.10", generatorHash: hash, runtimeHash: otherHash))
    }
}
#endif
