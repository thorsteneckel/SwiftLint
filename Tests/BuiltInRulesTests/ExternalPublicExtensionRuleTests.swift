import Foundation
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

@Suite(.rulesRegistered)
struct ExternalPublicExtensionRuleTests {
    @Test
    func missingCompilerArguments() {
        let file = SwiftLintFile(contents: "extension String { public func helper() {} }")
        #expect(ExternalPublicExtensionRule().validate(file: file, compilerArguments: []).isEmpty)
    }

    #if os(macOS)
    private var foreignFixture: String {
        """
            public struct External { public init() {} }
            internal struct Hidden {}
            @_spi(Secret) public struct SecretType {}
            public struct Box<T> {}
            public typealias First = External
            public typealias Chain = First
            public typealias Specialized = Box<Int>
            public typealias ForeignAlias = External
            public protocol ForeignProtocol {}
            """
    }

    private var clientFixture: String {
        """
            @_spi(Secret) @testable import ForeignKit
            public struct Local {}
            public protocol LocalProtocol {}
            public typealias LocalAlias = ForeignKit.External
            extension Local { public func own() {} }
            extension ForeignKit.External { private func hidden() {} }
            extension ForeignKit.External { public func visible() {} }
            public extension ForeignKit.External { func inherited() {} }
            extension ForeignKit.External: LocalProtocol {}
            extension ForeignKit.External: @retroactive ForeignProtocol {}
            extension LocalAlias { public func localAliasMember() {} }
            extension ForeignAlias { public func importedAliasMember() {} }
            extension Hidden { public func notPublicAPI() {} }
            extension SecretType { public func spiTypeMember() {} }
            extension ForeignKit.External { @_spi(Secret) public func spiMember() {} }
            extension Chain { public func chainNeedsReview() {} }
            extension Specialized { public func genericNeedsReview() {} }
            public extension ForeignKit.External { private(set) var number: Int { get { 0 } set {} } }
            extension ForeignKit.External {
            #if REVIEW_ENABLED
                public func conditionalMember() {}
            #else
                public func inactiveMember() {}
            #endif
            }
            public protocol WitnessProtocol { func witness() }
            extension ForeignKit.External: WitnessProtocol { public func witness() {} }
            extension ForeignKit.Box where T == Int { public func constrained() {} }
            """
    }

    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func externalModuleAccessAndAliases() throws {
        let directory = URL.cwd
        let module = directory.appending(path: "ForeignKit.swift")
        let client = directory.appending(path: "Client.swift")
        let cache = directory.appending(path: "ModuleCache").path
        try foreignFixture.write(to: module, atomically: true, encoding: .utf8)
        let source = clientFixture
        try source.write(to: client, atomically: true, encoding: .utf8)
        func runCompiler(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/xcrun")
            process.arguments = ["swiftc", "-module-cache-path", cache] + arguments
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try runCompiler(moduleArguments(module: module, directory: directory))
        try runCompiler(clientArguments(client: client, directory: directory))
        let sdkPath = try currentSDKPath()
        let file = try #require(SwiftLintFile(path: client, isTestFile: true))
        let arguments = [
            "-D",
            "REVIEW_ENABLED",
            "-module-name",
            "Client",
            "-sdk",
            sdkPath,
            "-module-cache-path",
            cache,
            "-I",
            directory.path,
            client.path,
        ]
        let violations = ExternalPublicExtensionRule().validate(file: file, compilerArguments: arguments)
        let witness = try #require(source.range(of: "public func witness()"))
        let witnessLine = source[..<witness.lowerBound].filter { $0 == "\n" }.count + 1
        let constrained = try #require(source.range(of: "public func constrained()"))
        let constrainedLine = source[..<constrained.lowerBound].filter { $0 == "\n" }.count + 1
        let expected = [7, 8, 11, 12, 18, 21, witnessLine, constrainedLine]
        #expect(violations.compactMap(\.location.line) == expected)
        for version in ["5", "6"] {
            let versionArguments = ["-swift-version", version] + arguments
            try runCompiler(["-typecheck"] + versionArguments)
            let versionFindings = ExternalPublicExtensionRule().validate(
                file: file, compilerArguments: versionArguments
            )
            #expect(versionFindings.compactMap(\.location.line) == expected)
        }

        let approved = try ExternalPublicExtensionRule(configuration: ["allowed_owner_modules": ["ForeignKit"]])
        #expect(approved.validate(file: file, compilerArguments: arguments).isEmpty)
        let integration = try ExternalPublicExtensionRule(configuration: ["allowed_modules": ["Client"]])
        #expect(integration.validate(file: file, compilerArguments: arguments).isEmpty)
    }

    private func currentSDKPath() throws -> String {
        let sdk = Process()
        let output = Pipe()
        sdk.executableURL = URL(filePath: "/usr/bin/xcrun")
        sdk.arguments = ["--show-sdk-path"]
        sdk.standardOutput = output
        try sdk.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        sdk.waitUntilExit()
        try #require(sdk.terminationStatus == 0)
        return try #require(String(data: data, encoding: .utf8))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func moduleArguments(module: URL, directory: URL) -> [String] {
        [
            "-enable-testing",
            "-emit-module",
            "-module-name",
            "ForeignKit",
            module.path,
            "-emit-module-path",
            directory.appending(path: "ForeignKit.swiftmodule").path,
        ]
    }

    private func clientArguments(client: URL, directory: URL) -> [String] {
        [
            "-typecheck",
            "-D",
            "REVIEW_ENABLED",
            "-module-name",
            "Client",
            "-I",
            directory.path,
            client.path,
        ]
    }
    #endif
}
