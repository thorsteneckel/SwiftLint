import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct FluentEmptyStringPolicyRuleTests {
    @Test
    func recognizesOnlySupportedOptionalStringSyntax() throws {
        let source = """
            final class Fixture: Model {
                @OptionalField(key: "a") var first: String?
                @OptionalField(key: "b") var second: Swift.String?
                @OptionalField(key: "c") var third: Optional<String>
                @OptionalField(key: "d") var count: Int?
                @OptionalField(key: "e") var required: String
                @Other(key: "f") var unrelated: String?
            }
            """
        let file = SwiftLintFile(contents: source, isTestFile: true)
        let positions = OptionalFluentStringVisitor().walk(tree: file.syntaxTree, handler: \.candidates)
            .map(\.field.utf8Offset)
        let expected = try ["first:", "second:", "third:"].map { name in
            let range = try #require(source.range(of: name))
            return source.utf8.distance(from: source.utf8.startIndex, to: range.lowerBound)
        }
        #expect(positions == expected)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_TEST_FLUENT_MODULE_DIR"] != nil ||
                        ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"] != nil
    ))  // swiftlint:disable:next function_body_length
    func checksOnlyConfiguredFieldsWithFluentWrapper() throws {
        let moduleArguments: [String]
        if let flags = ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"] {
            moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        } else {
            let moduleDir = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_TEST_FLUENT_MODULE_DIR"])
            moduleArguments = ["-I", moduleDir]
        }
        let source = """
            import Foundation
            import FluentKit
            final class User: Model, @unchecked Sendable {
                static let schema = "users"
                @ID(key: .id) var id: UUID?
                @OptionalField(key: "nickname") var nickname: String?
                @OptionalField(key: "qualified") var qualified: Swift.String?
                @OptionalField(key: "generic") var generic: Optional<String>
                @OptionalField(key: "unknown") var unknown: String?
                @OptionalField(key: "count") var count: Int?
                @Field(key: "required") var required: String
                init() {}
            }
            final class Unstored: Fields, @unchecked Sendable {
                @OptionalField(key: "orphan") var orphan: String?
                init() {}
            }
            enum Container {
                final class Nested: FluentKit.Model, @unchecked Sendable {
                    static let schema = "nested"
                    @ID(key: .id) var id: UUID?
                    @OptionalField(key: "nested") var nested: String?
                    init() {}
                }
            }
            final class Extended: Fields, @unchecked Sendable {
                static let schema = "extended"
                @ID(key: .id) var id: UUID?
                @OptionalField(key: "extension") var extensionField: String?
                init() {}
            }
            extension Extended: FluentKit.Model {}
            enum ForeignNamespace {
                protocol Model: Fields {}
                final class Fake: Model, @unchecked Sendable {
                    @OptionalField(key: "fake") var fake: String?
                    init() {}
                }
            }
            struct Unrelated {
                @propertyWrapper struct OptionalField<T> {
                    var wrappedValue: T?
                    init(key: String) { wrappedValue = nil }
                }
                @OptionalField(key: "value") var unrelated: String?
            }
            """
        let path = URL.cwd.appending(path: "FluentFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = moduleArguments + [
            "-module-name",
            "RuleFixture",
            "-sdk",
            sdkPath(),
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").path,
            path.filepath,
        ]
        #if os(macOS)
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + args
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        #endif
        func info(_ marker: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: marker))
            let offset = source.utf8.distance(from: source.utf8.startIndex, to: range.lowerBound)
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: args
            ).sendIfNotDisabled()
        }
        let fieldUSR = try #require(info("nickname: String?")["key.usr"] as? String)
        let wrapperUSR = try #require(info("OptionalField(key: \"nickname\")")["key.usr"] as? String)
        #expect(wrapperUSR == "s:9FluentKit6FieldsPAAE13OptionalFielda")
        let qualifiedUSR = try #require(info("qualified: Swift.String?")["key.usr"] as? String)
        let genericUSR = try #require(info("generic: Optional<String>")["key.usr"] as? String)
        #expect(try info("nickname: String?")["key.typeusr"] as? String == "$sSSSgD")
        #expect(try info("qualified: Swift.String?")["key.typeusr"] as? String == "$sSSSgD")
        #expect(try info("generic: Optional<String>")["key.typeusr"] as? String == "$sSSSgD")
        let modelInfo = try info("Model, @unchecked")
        #expect(modelInfo["key.usr"] as? String == "s:9FluentKit5ModelP")
        #expect(modelInfo["key.modulename"] as? String == "FluentKit")
        let orphanUSR = try #require(info("orphan: String?")["key.usr"] as? String)
        let fakeUSR = try #require(info("fake: String?")["key.usr"] as? String)
        let requiredUSR = try #require(info("required: String")["key.usr"] as? String)
        let unrelatedUSR = try #require(info("unrelated: String?")["key.usr"] as? String)
        let countUSR = try #require(info("count: Int?")["key.usr"] as? String)
        let nestedUSR = try #require(info("nested: String?")["key.usr"] as? String)
        let extensionUSR = try #require(info("extensionField: String?")["key.usr"] as? String)
        let qualifiedModel = try info("Model, @unchecked Sendable {\n        static let schema = \"nested\"")
        #expect(qualifiedModel["key.usr"] as? String == "s:9FluentKit5ModelP")
        #expect(qualifiedModel["key.modulename"] as? String == "FluentKit")
        var rule = FluentEmptyStringPolicyRule()
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        let selected = [
            fieldUSR,
            qualifiedUSR,
            genericUSR,
            requiredUSR,
            unrelatedUSR,
            countUSR,
            orphanUSR,
            fakeUSR,
            nestedUSR,
            extensionUSR,
        ]
        try rule.configuration.apply(configuration: ["equivalent_field_usrs": selected])
        let findings = rule.validate(file: file, compilerArguments: args)
        let lines = source.components(separatedBy: "\n")
        let expected = try [
            "nickname: String?",
            "qualified: Swift.String?",
            "generic: Optional<String>",
            "nested: String?",
        ].map { marker in
            try #require(lines.firstIndex { $0.contains(marker) }) + 1
        }
        #expect(findings.map(\.location.line) == expected)
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }
}
