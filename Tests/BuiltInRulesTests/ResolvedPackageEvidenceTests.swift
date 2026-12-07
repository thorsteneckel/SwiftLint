import Foundation
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct ResolvedPackageEvidenceTests {
    private let mapping = ResolvedPackageEvidence.Mapping(
        context: "release", file: "/project/Sources/A.swift", target: "App", module: "RenamedCrypto",
        identity: "crypto", location: "https://example.com/crypto.git"
    )
    private let advisory = ResolvedPackageEvidence.Advisory(
        id: "PROJECT-1", identity: "crypto", location: "https://example.com/crypto.git",
        lower: "1.0.0", upper: "2.0.0"
    )

    private func lock(_ state: String, kind: String? = "remoteSourceControl", format: Int = 3) -> Data {
        let kindField = kind.map { "\"kind\":\"\($0)\"," } ?? ""
        let json = #"{"version":\#(format),"pins":[{"identity":"crypto",\#(kindField)"#
            + #""location":"https://example.com/crypto.git","state":\#(state)}]}"#
        return Data(json.utf8)
    }

    private func evaluate(
        _ state: String,
        mappings: [ResolvedPackageEvidence.Mapping]? = nil,
        advisories: [ResolvedPackageEvidence.Advisory]? = nil,
        exceptions: [ResolvedPackageEvidence.Exception] = [],
        digest: String? = nil,
        module: String = "RenamedCrypto",
        kind: String? = "remoteSourceControl",
        format: Int = 3
    ) -> ResolvedPackageEvidence.Result {
        let data = lock(state, kind: kind, format: format)
        let evidence = ResolvedPackageEvidence(
            resolvedSHA256: digest ?? PackageEvidenceSHA256.hex(data)!,
            mappings: mappings ?? [mapping], advisories: advisories ?? [advisory],
            exceptions: exceptions)
        return evidence.evaluate(
            resolved: data, context: "release",
            file: "/project/Sources/A.swift", target: "App", module: module)
    }

    @Test
    func sha256KnownVectors() {
        #expect(PackageEvidenceSHA256.hex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(
            PackageEvidenceSHA256.hex(Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(
            PackageEvidenceSHA256.hex(Data([0, 255]))
                == "06eb7d6a69ee19e5fbdf749018d3d2abfa04bcbd1365db312eb86dc7169389b8")
    }

    @Test
    func versionsAndAliasedModule() {
        #expect(
            evaluate(#"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#)
                == .affected(["PROJECT-1"]))
        #expect(evaluate(#"{"version":"2.0.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#) == .unaffected)
        #expect(
            evaluate(#"{"version":"1.0.0-rc.1","revision":"0123456789abcdef0123456789abcdef01234567"}"#) == .unverified)
        #expect(
            evaluate(#"{"version":"1.5.0-beta.1","revision":"0123456789abcdef0123456789abcdef01234567"}"#)
                == .unverified)
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#, module: "OtherProduct")
                == .unverified)
    }

    @Test
    func evaluatesRepositorySwiftPMLockfile() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "Package.resolved"))
        let mapping = ResolvedPackageEvidence.Mapping(
            context: "release", file: "/project/Client.swift", target: "App", module: "CryptoSwift",
            identity: "cryptoswift", location: "https://github.com/krzyzanowskim/CryptoSwift.git"
        )
        let advisory = ResolvedPackageEvidence.Advisory(
            id: "TEST-ONLY", identity: mapping.identity, location: mapping.location,
            lower: "1.10.0", upper: "1.10.1"
        )
        let evidence = ResolvedPackageEvidence(
            resolvedSHA256: try #require(PackageEvidenceSHA256.hex(data)),
            mappings: [mapping], advisories: [advisory], exceptions: [])
        #expect(
            evidence.evaluate(
                resolved: data, context: "release", file: "/project/Client.swift",
                target: "App", module: "CryptoSwift") == .affected(["TEST-ONLY"]))
    }

    @Test
    func validatesPinKindAndRevision() {
        let normal = #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#
        #expect(evaluate(normal, format: 2) == .affected(["PROJECT-1"]))
        #expect(evaluate(normal, format: 3) == .affected(["PROJECT-1"]))
        #expect(evaluate(normal, kind: "registry") == .unverified)
        #expect(evaluate(normal, kind: "localSourceControl") == .unverified)
        #expect(evaluate(normal, kind: "") == .unverified)
        #expect(evaluate(normal, kind: nil) == .unverified)
        #expect(evaluate(#"{"version":"1.5.0"}"#) == .unverified)
        #expect(evaluate(#"{"version":"1.5.0","revision":""}"#) == .unverified)
        #expect(evaluate(#"{"version":"1.5.0","revision":"not-a-revision"}"#) == .unverified)
    }

    @Test
    func missingOrAmbiguousEvidence() {
        #expect(evaluate(#"{"revision":"0123456789abcdef0123456789abcdef01234567"}"#) == .unverified)
        #expect(
            evaluate(#"{"version":"2.0.0","branch":"main","revision":"0123456789abcdef0123456789abcdef01234567"}"#)
                == .unverified)
        #expect(evaluate(#"{"version":"2.0.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#) == .unaffected)
        #expect(evaluate(#"{"version":"1.5","revision":"0123456789abcdef0123456789abcdef01234567"}"#) == .unverified)
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#,
                mappings: [mapping, mapping]) == .unverified)
        #expect(
            evaluate(#"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#, advisories: [])
                == .unverified)
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#,
                digest: String(repeating: "b", count: 64)) == .unverified)
    }

    @Test
    func exceptionIsScopedToExactFileAndContext() {
        let exception = ResolvedPackageEvidence.Exception(
            advisory: "PROJECT-1", context: "release", file: "/project/Sources/A.swift", target: "App",
            identity: "crypto", location: "https://example.com/crypto.git"
        )
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#, exceptions: [exception])
                == .exempt(["PROJECT-1"]))
        let otherFile = ResolvedPackageEvidence.Exception(
            advisory: "PROJECT-1", context: "release", file: "/project/Sources/B.swift", target: "App",
            identity: "crypto", location: "https://example.com/crypto.git"
        )
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#, exceptions: [otherFile])
                == .affected(["PROJECT-1"]))
        let duplicateID = ResolvedPackageEvidence.Advisory(
            id: "PROJECT-1", identity: "crypto", location: "https://example.com/crypto.git",
            lower: "1.5.0", upper: "3.0.0"
        )
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#,
                advisories: [advisory, duplicateID],
                exceptions: [exception]) == .unverified)
        #expect(
            evaluate(
                #"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#,
                advisories: [advisory, duplicateID]) == .unverified)
    }

    #if canImport(Darwin) || canImport(Glibc)
        private func checkUnmatchedArguments(
            rule: ResolvedPackageEvidenceRule, file: SwiftLintFile, source: URL
        ) {
            for arguments in [
                [source.filepath],
                ["-module-name", "Other", source.filepath],
                ["-module-name"],
                ["-module-name", "App", "-module-name", "App", source.filepath],
                ["-module-name", "App"],
                ["-module-name", "App", source.filepath, source.filepath],
                ["-module-name", "App", "-o", source.filepath],
                ["-module-name", "App", "-filelist", "inputs", source.filepath],
                ["-module-name", "App", "Client.swift", source.filepath],
                ["-module-name", "App", "@arguments", source.filepath],
                ["-module-name", "App", "-primary-file", "/other.swift", source.filepath],
                ["-module-name", "App", "-primary-file", source.filepath, "-primary-file", "/other.swift"],
            ] {
                let unmatched = rule.validate(file: file, compilerArguments: arguments)
                #expect(unmatched.count == 2)
                #expect(unmatched.allSatisfy { $0.reason.contains("unverified") })
            }
        }

        @Test(.temporaryDirectory)
        func reportsAffectedAndUnverifiedImports() throws {
            let source = URL.cwd.appending(path: "Client.swift")
            let resolved = URL.cwd.appending(path: "Package.resolved")
            try "import RenamedCrypto\n#if os(macOS)\nimport RenamedCrypto\n#endif\n".write(
                to: source, atomically: true, encoding: .utf8)
            let bytes = lock(#"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#)
            try bytes.write(to: resolved)
            let file = try #require(SwiftLintFile(path: source, isTestFile: true))
            let rule = try ResolvedPackageEvidenceRule(configuration: [
                "file": source.filepath,
                "module": "RenamedCrypto",
                "context": "release",
                "target": "App",
                "lockfile": resolved.filepath,
                "sha256": try #require(PackageEvidenceSHA256.hex(bytes)),
                "identity": "crypto",
                "location": "https://example.com/crypto.git",
                "advisory": "PROJECT-1",
                "lower": "1.0.0",
                "upper": "2.0.0",
            ])
            let findings = rule.validate(file: file, compilerArguments: ["-module-name", "App", source.filepath])
            #expect(findings.count == 2)
            #expect(findings[0].reason.contains("PROJECT-1"))
            #expect(findings[1].reason.contains("unverified"))
            let missingCompiler = rule.validate(file: file, compilerArguments: [])
            #expect(missingCompiler.count == 2)
            #expect(missingCompiler.allSatisfy { $0.reason.contains("unverified") })
            checkUnmatchedArguments(rule: rule, file: file, source: source)
            let primary = rule.validate(
                file: file, compilerArguments: ["-module-name", "App", "-primary-file", source.filepath])
            #expect(primary.first?.reason.contains("PROJECT-1") == true)
            for invalid in [
                ["module": "", "file": source.filepath],
                ["module": "RenamedCrypto", "file": "Client.swift"],
                ["module": "RenamedCrypto", "file": URL.cwd.appending(path: "missing.swift").filepath],
            ] {
                let invalidRule = try ResolvedPackageEvidenceRule(configuration: invalid)
                let result = invalidRule.validate(
                    file: file, compilerArguments: ["-module-name", "App", source.filepath])
                #expect(result.count == 1)
                #expect(result[0].reason.contains("configuration is unverified"))
            }
            try lock(#"{"version":"2.0.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#).write(to: resolved)
            let changed = rule.validate(file: file, compilerArguments: ["-module-name", "App", source.filepath])
            #expect(changed.count == 2)
            #expect(changed.allSatisfy { $0.reason.contains("unverified") })
        }

        @Test(.temporaryDirectory)
        func cryptoKitSymbolUseIsNotAPackageFinding() throws {
            let source = URL.cwd.appending(path: "Client.swift")
            let resolved = URL.cwd.appending(path: "Package.resolved")
            let cryptoUse = "import CryptoKit\nlet digest = Insecure.SHA1.hash(data: Data())\n"
            try ("import RenamedCrypto\n" + cryptoUse).write(to: source, atomically: true, encoding: .utf8)
            let bytes = lock(#"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#)
            try bytes.write(to: resolved)
            let configuration: [String: String] = [
                "file": source.filepath,
                "module": "RenamedCrypto",
                "context": "release",
                "target": "App",
                "lockfile": resolved.filepath,
                "sha256": try #require(PackageEvidenceSHA256.hex(bytes)),
                "identity": "crypto",
                "location": "https://example.com/crypto.git",
                "advisory": "PROJECT-1",
                "lower": "1.0.0",
                "upper": "2.0.0",
            ]
            let rule = try ResolvedPackageEvidenceRule(configuration: configuration)
            let arguments = ["-module-name", "App", source.filepath]
            let affectedFile = try #require(SwiftLintFile(path: source, isTestFile: true))
            let findings = rule.validate(file: affectedFile, compilerArguments: arguments)
            #expect(findings.count == 1)
            #expect(findings.first?.reason.contains("PROJECT-1") == true)
            #expect(findings.first?.location.line == 1)

            try cryptoUse.write(to: source, atomically: true, encoding: .utf8)
            let symbolOnlyFile = try #require(SwiftLintFile(path: source, isTestFile: true))
            #expect(rule.validate(file: symbolOnlyFile, compilerArguments: arguments).isEmpty)
        }

        @Test(.temporaryDirectory)
        func configuredExceptionRequiresEveryScopeAndVerifiedEvidence() throws {
            let source = URL.cwd.appending(path: "Client.swift")
            let resolved = URL.cwd.appending(path: "Package.resolved")
            try "import RenamedCrypto\n#if os(macOS)\nimport RenamedCrypto\n#endif\n".write(
                to: source, atomically: true, encoding: .utf8
            )
            let bytes = lock(#"{"version":"1.5.0","revision":"0123456789abcdef0123456789abcdef01234567"}"#)
            try bytes.write(to: resolved)
            let file = try #require(SwiftLintFile(path: source, isTestFile: true))
            let base: [String: String] = [
                "file": source.filepath,
                "module": "RenamedCrypto",
                "context": "release",
                "target": "App",
                "lockfile": resolved.filepath,
                "sha256": try #require(PackageEvidenceSHA256.hex(bytes)),
                "identity": "crypto",
                "location": "https://example.com/crypto.git",
                "advisory": "PROJECT-1",
                "lower": "1.0.0",
                "upper": "2.0.0",
                "exception_file": source.filepath,
                "exception_module": "RenamedCrypto",
                "exception_context": "release",
                "exception_target": "App",
                "exception_identity": "crypto",
                "exception_location": "https://example.com/crypto.git",
                "exception_advisory": "PROJECT-1",
            ]
            let arguments = ["-module-name", "App", source.filepath]
            let exempt = try ResolvedPackageEvidenceRule(configuration: base).validate(
                file: file, compilerArguments: arguments)
            #expect(exempt.count == 1)
            #expect(exempt[0].reason.contains("unverified"))
            for key in [
                "exception_file",
                "exception_module",
                "exception_context",
                "exception_target",
                "exception_identity",
                "exception_location",
                "exception_advisory",
            ] {
                var mismatch = base
                mismatch[key] = "different"
                let findings = try ResolvedPackageEvidenceRule(configuration: mismatch)
                    .validate(file: file, compilerArguments: arguments)
                #expect(findings.count == 2)
                #expect(findings[0].reason.contains("PROJECT-1"))
                #expect(findings[1].reason.contains("unverified"))
            }
            let missingCompiler = try ResolvedPackageEvidenceRule(configuration: base)
                .validate(file: file, compilerArguments: [])
            #expect(missingCompiler.count == 2)
            #expect(missingCompiler.allSatisfy { $0.reason.contains("unverified") })
        }

    #else
        @Test(.temporaryDirectory)
        func unsupportedPlatformReportsUnverified() throws {
            let source = URL.cwd.appending(path: "Client.swift")
            try "import RenamedCrypto".write(to: source, atomically: true, encoding: .utf8)
            let file = try #require(SwiftLintFile(path: source, isTestFile: true))
            let rule = try ResolvedPackageEvidenceRule(configuration: [
                "file": source.filepath,
                "module": "RenamedCrypto",
                "context": "release",
                "target": "App",
            ])
            let findings = rule.validate(file: file, compilerArguments: ["-module-name", "App", source.filepath])
            #expect(!findings.isEmpty)
            #expect(findings.allSatisfy { $0.reason.contains("unverified") })
        }
    #endif

    @Test
    func semanticVersionPrecedence() throws {
        let ordered = [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0",
        ]
        let versions = try ordered.map { try #require(PackageSemanticVersion($0)) }
        for index in 1..<versions.count {
            #expect(versions[index - 1] < versions[index])
        }
        #expect(PackageSemanticVersion("01.0.0") == nil)
        #expect(PackageSemanticVersion("1.0.0-01") == nil)
        #expect(PackageSemanticVersion("1.0.0+build") == PackageSemanticVersion("1.0.0"))
    }
}
