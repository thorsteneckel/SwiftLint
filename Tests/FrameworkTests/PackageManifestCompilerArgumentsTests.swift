@testable import SwiftLintFramework
import Testing

@Suite
struct PackageManifestCompilerArgumentsTests {
    @Test
    func usesManifestTypeCheckingOptionsAndQuotedPaths() {
        let log = """
            warning: 'sample': '/swift tools/swift-frontend' -frontend -c -primary-file '/my app/Package.swift' \
            -target arm64-apple-macosx14.0 -I '/swift tools/ManifestAPI' -vfsoverlay /temporary/vfs.yaml \
            -D RELEASE -swift-version 6 -package-description-version 6.0.0 -module-name main -o /temporary/output.o
            /usr/bin/swift-frontend -frontend -c -primary-file App.swift -module-name Sample
            """
        #expect(CompilerArgumentsExtractor.allCompilerInvocations(compilerLogs: log) == [
            [
                "/my app/Package.swift",
                "-target",
                "arm64-apple-macosx14.0",
                "-I",
                "/swift tools/ManifestAPI",
                "-D",
                "RELEASE",
                "-swift-version",
                "6",
                "-package-description-version",
                "6.0.0",
                "-module-name",
                "main",
            ],
        ])
    }
}
