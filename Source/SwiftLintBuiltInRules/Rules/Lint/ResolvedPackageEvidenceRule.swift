import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

struct ResolvedPackageEvidenceRule: AnalyzerRule {
    var configuration = ResolvedPackageEvidenceConfiguration()
    static let description = RuleDescription(
        identifier: "resolved_package_evidence",
        name: "Resolved Package Evidence",
        description: "Review a configured import against explicit package version evidence",
        rationale: """
            This rule checks only the configured file and import. The project asserts its target, build context,
            package origin and advisory range. These assertions are not discovered or independently verified.
            Unavailable or ambiguous evidence and conditional imports produce unverified findings. No result
            establishes that a dependency is generally safe.
            """,
        kind: .lint, nonTriggeringExamples: [], triggeringExamples: [], requiresFileOnDisk: true
    )

    // swiftlint:disable:next function_body_length
    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let configuredPath = configuration.file
        var isDirectory: ObjCBool = false
        guard !configuration.module.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            // NSString preserves Foundation path semantics for this check.
            // swiftlint:disable:next legacy_objc_type
            (configuredPath as NSString).isAbsolutePath,
            FileManager.default.fileExists(atPath: configuredPath, isDirectory: &isDirectory), !isDirectory.boolValue
        else {
            return [
                StyleViolation(
                    ruleDescription: Self.description, severity: configuration.severity,
                    location: Location(file: file, byteOffset: ByteCount(0)),
                    reason: "Package evidence configuration is unverified"),
            ]
        }
        guard let path = file.path?.filepath, path == configuredPath else { return [] }
        let visitor = PackageEvidenceImports(module: configuration.module)
        visitor.walk(file.syntaxTree)
        let data = Self.readLockfile(configuration.lockfile)
        let mapping = ResolvedPackageEvidence.Mapping(
            context: configuration.context, file: path,
            target: configuration.target, module: configuration.module, identity: configuration.identity,
            location: configuration.location)
        let advisory = ResolvedPackageEvidence.Advisory(
            id: configuration.advisory, identity: configuration.identity,
            location: configuration.location, lower: configuration.lower, upper: configuration.upper)
        let exception = ResolvedPackageEvidence.Exception(
            advisory: configuration.exceptionAdvisory, context: configuration.exceptionContext,
            file: configuration.exceptionFile, target: configuration.exceptionTarget,
            identity: configuration.exceptionIdentity, location: configuration.exceptionLocation
        )
        let exceptionMatchesModule =
            configuration.exceptionModule == configuration.module && !configuration.exceptionModule.isEmpty
        let evidence = ResolvedPackageEvidence(
            resolvedSHA256: configuration.sha256, mappings: [mapping],
            advisories: [advisory],
            exceptions: exceptionMatchesModule ? [exception] : [])
        let moduleFlags = compilerArguments.indices.filter { compilerArguments[$0] == "-module-name" }
        let targetMatches =
            moduleFlags.count == 1 && moduleFlags[0] + 1 < compilerArguments.count
            && compilerArguments[moduleFlags[0] + 1] == configuration.target
        let configured =
            targetMatches && Self.hasUniqueCompilerInput(path, in: compilerArguments) && !configuration.context.isEmpty
            && !configuration.target.isEmpty && !configuration.identity.isEmpty && !configuration.location.isEmpty
        return visitor.imports.compactMap { item in
            let result: ResolvedPackageEvidence.Result
            if configured, !item.conditional, let data {
                result = evidence.evaluate(
                    resolved: data, context: configuration.context, file: path,
                    target: configuration.target, module: configuration.module)
            } else {
                result = .unverified
            }
            let reason: String
            switch result {
            case .affected(let ids):
                reason = "Configured package evidence matches advisory: " + ids.joined(separator: ", ")
            case .unverified: reason = "Configured package import is unverified"
            case .unaffected, .exempt: return nil
            }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: item.position), reason: reason)
        }
    }

    static func hasUniqueCompilerInput(_ path: String, in arguments: [String]) -> Bool {
        let primaryFlags = arguments.indices.filter { arguments[$0] == "-primary-file" }
        if !primaryFlags.isEmpty {
            guard primaryFlags.count == 1, let flag = primaryFlags.first, flag + 1 < arguments.count,
                arguments[flag + 1] == path
            else { return false }
        }
        guard !arguments.contains(where: { $0.hasPrefix("@") || $0 == "-filelist" || $0 == "-primary-filelist" }),
            // swiftlint:disable:next legacy_objc_type
            !arguments.contains(where: { $0.hasSuffix(".swift") && !($0 as NSString).isAbsolutePath }),
            arguments.filter({ $0 == path }).count == 1,
            let index = arguments.firstIndex(of: path)
        else { return false }
        if index > 0, arguments[index - 1].hasPrefix("-"), arguments[index - 1] != "-primary-file" {
            return false
        }
        return true
    }

    static func readLockfile(_ path: String) -> Data? {
        #if canImport(Darwin) || canImport(Glibc)
            guard !path.isEmpty else { return nil }
            let descriptor = path.withCString { open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) }
            guard descriptor >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var metadata = stat()
            let limit = 4 * 1024 * 1024
            guard fstat(descriptor, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
                metadata.st_size >= 0, metadata.st_size <= limit
            else { return nil }
            var data = Data()
            while true {
                do {
                    guard let chunk = try handle.read(upToCount: min(65_536, limit + 1 - data.count)),
                        !chunk.isEmpty
                    else { return data }
                    data.append(chunk)
                    guard data.count <= limit else { return nil }
                } catch {
                    return nil
                }
            }
        #else
            return nil
        #endif
    }
}

private final class PackageEvidenceImports: SyntaxVisitor {
    let module: String
    var imports: [(position: AbsolutePosition, conditional: Bool)] = []

    init(module: String) {
        self.module = module
        super.init(viewMode: .sourceAccurate)
    }
    override func visitPost(_ node: ImportDeclSyntax) {
        guard node.path.first?.name.text == module else { return }
        var parent = node.parent
        var conditional = false
        while let current = parent {
            if current.is(IfConfigClauseSyntax.self) {
                conditional = true
                break
            }
            parent = current.parent
        }
        imports.append((node.positionAfterSkippingLeadingTrivia, conditional))
    }
}
