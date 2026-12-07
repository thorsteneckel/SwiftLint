# Resolved package evidence investigation

The opt-in `resolved_package_evidence` analyzer checks one explicitly configured import
in one file. Configuration supplies the target, build context, import name including
any module alias, package identity, location, advisory range, root lockfile path and
expected SHA-256. These mappings are project assertions, not a discovered SwiftPM
graph. Supply the actual root lockfile for the relevant build. The rule hashes the
same bounded bytes it decodes. On Darwin and Glibc-based Linux it rejects a symlink
in the final path component, non-regular files and files over 4 MiB. Parent path
components may be symlinks and are not independently validated. Musl-based Linux,
Windows and other platforms currently report unverified.

The rule reports unverified for a configured import with unavailable or invalid
evidence, missing compiler arguments or conditional compilation. A finding means
configured evidence intersects the advisory range, not that reachability or
exploitability has been proven. Outside-range results apply only to the configured
advisory. The current rule accepts one mapping, one advisory and one explicitly scoped
exception. Paths are matched exactly. An import in another file or a different
module is outside this configured scope, not established safe. The compiler arguments must contain exactly one `-module-name` matching the
configured target. The configured source must appear exactly once as an absolute
compiler input or `-primary-file`, and the file must exist. Response files, file lists,
relative Swift inputs and ambiguous option values remain unverified. Missing module
names and invalid source paths produce an unverified configuration finding. These
checks do not establish module-graph provenance, target membership or package origin.

An advisory names the exact package identity and location and a half-open SemVer range.
An exception applies only to the same advisory, context, file, target, identity and
location. A result of `unaffected` means only that the version is outside the configured
ranges, not that the dependency is generally safe. An exception is returned separately.
The absence of a matching advisory, missing or ambiguous mappings or pins, an invalid
version, any prerelease version, duplicate advisory IDs, an unsupported lockfile format,
a digest mismatch and a revision-only pin are unverified. Prerelease versions require
an explicit policy that this core does not yet support. Revisions are not interpreted as
versions. Only remote source-control pins with a version and a 40- or 64-digit
hexadecimal revision are evaluated. Registry pins and local source-control pins remain
unverified because their origin binding is not established by this rule. Local
packages are not resolved from this lockfile. No aliases, package origins, active conditional imports, target
membership, products or dependencies are inferred from names or source paths.

Unverified configured imports are emitted as distinct diagnostics. Real SwiftPM
fixture tests and independently verified build and target membership remain open. The
operator must identify which `Package.resolved` belongs to the build. SwiftPM ignores the lockfile of a package
when that package is used as another package's dependency.

On the existing `parity` branch, `restricted_imports` checks configured import names
without resolved versions. The existing cryptographic rules address operations rather
than package version advisories. Dependency scanners can independently audit lockfiles
but do not by themselves establish that a specific target imports a particular module.

An exception is an explicit project decision for one affected advisory. Configure
`exception_advisory`, `exception_context`, `exception_file`, `exception_target`,
`exception_module`, `exception_identity`, and `exception_location` to the exact
values of the affected case. Empty or mismatched values do not exempt it. The
exception does not suppress conditional imports or unavailable, stale, malformed,
ambiguous, or otherwise unverified evidence. Changing the primary configuration
does not automatically widen the exception to the new values.

## Related evidence and boundaries

[Dependabot's supported ecosystems documentation](https://docs.github.com/en/code-security/reference/supply-chain-security/supported-ecosystems-and-repositories)
list Swift 5 and 6 and describe support for Git-based private dependencies, while
Swift registries and non-declarative manifests are not supported. Dependabot is
an independent dependency update and advisory workflow. This analyzer instead
checks a project-supplied advisory and exact lockfile pin for one configured import.
It neither obtains advisory data nor proves that the imported module originated
from the configured package. The two workflows address different evidence and
neither establishes runtime reachability for this rule.

SwiftPM's [PackageDescription reference](https://docs.swift.org/package-manager/PackageDescription/PackageDescription.html)
describes package targets and dependencies, including dependencies on package
products and conditional target dependencies. A product can contain multiple
targets. A resolved version in `Package.resolved` alone does not establish which
product, target, or module supplies a particular source import in a given build.
The current rule does not resolve that graph or evaluate those conditions. Its
file, target, module, package and context mapping is a project assertion.

[`CryptoKit.Insecure`](https://developer.apple.com/documentation/cryptokit/insecure)
is an API namespace for legacy algorithms, including MD5 and SHA-1, not a SwiftPM
package identity. Checking whether code uses one of those symbols requires symbol
analysis and a separate policy. A package version finding or a clean result from
this rule does not establish whether those APIs are used or whether their use is
appropriate.
