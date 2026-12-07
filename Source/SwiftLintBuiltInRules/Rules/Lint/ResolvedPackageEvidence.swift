import Foundation
import SwiftLintCore

/// A project assertion, not an independently discovered SwiftPM module graph.
struct ResolvedPackageEvidence {
    struct Mapping: Equatable {
        let context: String
        let file: String
        let target: String
        let module: String
        let identity: String
        let location: String
    }

    struct Advisory {
        let id: String
        let identity: String
        let location: String
        let lower: String
        let upper: String
    }

    struct Exception {
        let advisory: String
        let context: String
        let file: String
        let target: String
        let identity: String
        let location: String
    }

    enum Result: Equatable {
        case affected([String])
        case unaffected
        case exempt([String])
        case unverified
    }

    private struct Lockfile: Decodable {
        // swiftlint:disable:next nesting
        struct Pin: Decodable {
            // swiftlint:disable:next nesting
            struct State: Decodable {
                let version: String?
                let branch: String?
                let revision: String?
            }

            let identity: String
            let kind: String
            let location: String
            let state: State
        }

        let version: Int
        let pins: [Pin]
    }

    /// Expected SHA-256 of the exact lockfile bytes.
    let resolvedSHA256: String
    let mappings: [Mapping]
    let advisories: [Advisory]
    let exceptions: [Exception]

    func evaluate(
        resolved: Data,
        context: String,
        file: String,
        target: String,
        module: String
    ) -> Result {
        guard let sha256 = PackageEvidenceSHA256.hex(resolved), sha256 == resolvedSHA256,
            let lockfile = try? JSONDecoder().decode(Lockfile.self, from: resolved),
            [2, 3].contains(lockfile.version)
        else { return .unverified }
        let candidates = mappings.filter {
            $0.context == context && $0.file == file && $0.target == target && $0.module == module
        }
        guard candidates.count == 1, let mapping = candidates.first else { return .unverified }
        let pins = lockfile.pins.filter { $0.identity == mapping.identity }
        guard pins.count == 1, let pin = pins.first, pin.kind == "remoteSourceControl",
            pin.location == mapping.location, pin.state.branch == nil,
            let revision = pin.state.revision, [40, 64].contains(revision.utf8.count),
            revision.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
            let versionText = pin.state.version,
            let version = PackageSemanticVersion(versionText), !version.isPrerelease
        else { return .unverified }
        let matching = advisories.filter { $0.identity == mapping.identity && $0.location == mapping.location }
        guard !matching.isEmpty, Set(advisories.map(\.id)).count == advisories.count else { return .unverified }
        var affected = [String]()
        var exempted = [String]()
        for advisory in matching {
            guard !advisory.id.isEmpty, let lower = PackageSemanticVersion(advisory.lower),
                let upper = PackageSemanticVersion(advisory.upper), lower < upper
            else { return .unverified }
            guard lower <= version, version < upper else { continue }
            let exempt = exceptions.contains {
                $0.advisory == advisory.id && $0.context == context && $0.file == file && $0.target == target
                    && $0.identity == mapping.identity && $0.location == mapping.location
            }
            if exempt {
                exempted.append(advisory.id)
            } else {
                affected.append(advisory.id)
            }
        }
        if !affected.isEmpty {
            return .affected(affected.sorted())
        }
        if !exempted.isEmpty {
            return .exempt(exempted.sorted())
        }
        return .unaffected
    }
}

/// Strict SemVer precedence. Build metadata does not change precedence.
struct PackageSemanticVersion: Comparable {
    private let core: [UInt64]
    private let prerelease: [String]
    var isPrerelease: Bool { !prerelease.isEmpty }

    init?(_ value: String) {
        let buildSplit = value.split(separator: "+", omittingEmptySubsequences: false)
        guard buildSplit.count <= 2 else { return nil }
        func validIdentifiers(_ value: Substring, numericLeadingZero: Bool) -> [String]? {
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard
                parts.allSatisfy({ part in
                    !part.isEmpty
                        && part.utf8.allSatisfy {
                            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
                        }
                        && !(numericLeadingZero && part.count > 1 && part.first == "0"
                            && part.utf8.allSatisfy {
                                (48...57).contains($0)
                            })
                })
            else { return nil }
            return parts.map(String.init)
        }
        if buildSplit.count == 2, validIdentifiers(buildSplit[1], numericLeadingZero: false) == nil {
            return nil
        }
        let versionParts = buildSplit[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = versionParts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3,
            numbers.allSatisfy({ part in
                !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) }
                    && !(part.count > 1 && part.first == "0")
            })
        else { return nil }
        let parsed = numbers.compactMap { UInt64($0) }
        guard parsed.count == 3 else { return nil }
        core = parsed
        if versionParts.count == 2 {
            guard let identifiers = validIdentifiers(versionParts[1], numericLeadingZero: true) else { return nil }
            prerelease = identifiers
        } else {
            prerelease = []
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for (left, right) in zip(lhs.core, rhs.core) where left != right {
            return left < right
        }
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty {
            return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty
        }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            let leftNumeric = left.utf8.allSatisfy { (48...57).contains($0) }
            let rightNumeric = right.utf8.allSatisfy { (48...57).contains($0) }
            if leftNumeric != rightNumeric {
                return leftNumeric
            }
            if leftNumeric, left.count != right.count {
                return left.count < right.count
            }
            return left.utf8.lexicographicallyPrecedes(right.utf8)
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
