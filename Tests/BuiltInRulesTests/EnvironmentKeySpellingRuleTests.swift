@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EnvironmentKeySpellingRuleTests {
    @Test(arguments: [
        #"Foundation.ProcessInfo.processInfo.environment["server_port"]"#,
        #"Musl.getenv("server_port")"#,
        #"Darwin.getenv("server\u{5F}port")"#,
        ##"Glibc.getenv(#"server_port"#)"##,
        "import Darwin\nlet value = getenv(\"Server_Port\")",
    ])
    func reportsTheConfiguredSpelling(source: String) throws {
        let rule = try EnvironmentKeySpellingRule(configuration: [
            "expected_keys": ["SERVER_PORT"],
            "severity": "error",
        ])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.severity) == [.error])
        #expect(result.first?.reason.contains("`SERVER_PORT`") == true)
    }

    @Test(arguments: [
        #"Darwin.getenv("http_proxy")"#,
        #"Foundation.ProcessInfo.processInfo.environment["SERVER_PORT"]"#,
        #"Foundation.ProcessInfo.processInfo.environment["server_\(suffix)"]"#,
        #"Foo.getenv("server_port")"#,
        #"Options.ProcessInfo.processInfo.environment["server_port"]"#,
        #"Glibc.getenv(key)"#,
        #"func read(Foundation: Client) { _ = Foundation.ProcessInfo.processInfo.environment["server_port"] }"#,
        #"struct Darwin {}; let value = Darwin.getenv("server_port")"#,
        "import struct Foundation.Data\nlet value = getenv(\"server_port\")",
        "import Darwin\nimport func Custom.getenv\ngetenv(\"server_port\")",
        "import Darwin\n#if CUSTOM\nfunc getenv(_ name: String) {}\n#endif\ngetenv(\"server_port\")",
        "import Darwin\nfunc getenv(_ name: String) {}\ngetenv(\"server_port\")",
        "import Darwin\nclass Reader { func getenv(_ s: String) {}\nfunc use() { getenv(\"server_port\") } }",
    ])
    func preservesExternalNamesAndShadowedAPIs(source: String) throws {
        let rule = try EnvironmentKeySpellingRule(configuration: ["expected_keys": ["SERVER_PORT", "HTTP_PROXY_OTHER"]])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func preservesBothConfiguredCaseSensitiveKeys() throws {
        let rule = try EnvironmentKeySpellingRule(configuration: ["expected_keys": ["Foo", "FOO"]])
        let file = SwiftLintFile(contents: #"Darwin.getenv("Foo"); Darwin.getenv("FOO"); Darwin.getenv("foo")"#)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("`FOO` or `Foo`") == true)
    }
}
