import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.sourceKitRequestsWithoutRule)
struct LoggerIdentityRuleTests {
    #if canImport(OSLog)
    @Test
    func checksRealOSLogConstructorsAndConfiguredFactory() throws {
        let source = """
            import OSLog
            import os
            func approvedFactory() -> Logger { let nested = { Logger() }; _ = nested; return Logger() }
            func configure(injected: Logger) {
                _ = injected
                _ = Logger()
                _ = Logger(subsystem: "com.example", category: "network")
                _ = Logger(subsystem: "other", category: "network")
                _ = Logger(subsystem: subsystem, category: "network")
                _ = Logger(subsystem: "com.example", category: "bad")
                _ = os.Logger()
                _ = Logger.init()
                _ = Logger(subsystem: "", category: "network")
                _ = Logger(subsystem: #"com.example"#, category: "network")
            }
            let subsystem = "dynamic"
            func unrelated() {
                struct Logger { init() {} }
                _ = Logger()
            }
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url, isTestFile: true))
        let arguments = ["-sdk", sdkPath(), "-module-name", "PolicyDemo", url.path]
        let range = try #require(source.range(of: "approvedFactory"))
        let response = try Request.cursorInfoWithoutSymbolGraph(
            file: url.path, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let usr = try #require(response["key.usr"] as? String)
        var rule = LoggerIdentityRule()
        try rule.configuration.apply(configuration: [
            "target_modules": ["PolicyDemo"],
            "allowed_subsystems": ["com.example"],
            "allowed_categories": ["network"],
            "approved_factory_usrs": [usr],
        ])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        #expect(findings.map(\.location.line) == [3, 6, 8, 10, 11, 12, 13])
        let otherArguments = ["-sdk", sdkPath(), "-module-name", "Other", url.path]
        #expect(rule.validate(file: file, compilerArguments: otherArguments).isEmpty)
        var noFactoryExemption = LoggerIdentityRule()
        try noFactoryExemption.configuration.apply(configuration: [
            "target_modules": ["PolicyDemo"],
            "allowed_subsystems": ["com.example"],
            "allowed_categories": ["network"],
        ])
        let factoryFindings = noFactoryExemption.validate(file: file, compilerArguments: arguments)
        #expect(factoryFindings.map(\.location.line).filter { $0 == 3 }.count == 2)
        #expect(LoggerIdentityRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }
    #endif

    @Test(arguments: [
        "Logger()",
        "Logger(subsystem: \"example\", category: \"db\")",
        "os.Logger()",
        "Logger.init()",
        "os.Logger.init()",
        "Logger(subsystem: \"\", category: \"db\")",
    ])
    func visitsStaticConstructors(source: String) {
        let visitor = LoggerIdentityVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.count == 1)
    }

    @Test(arguments: [
        "Logger(subsystem: id, category: \"db\")",
        "Logger(subsystem: \"\\(id)\", category: \"db\")",
        "makeLogger()",
        "injectedLogger",
    ])
    func ignoresDynamicOrInjectedValues(source: String) {
        let visitor = LoggerIdentityVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.isEmpty)
    }
}
