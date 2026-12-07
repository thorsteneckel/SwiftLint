import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct UnsafeLeafTagDefaultRuleTests {
    @Test
    func registeredViolationUsesValidDefaultReason() throws {
        let registered = try #require(RuleRegistry.shared.rule(forID: "unsafe_leaf_tag_default"))
        let file = SwiftLintFile(contents: "")
        let violation = StyleViolation(ruleDescription: registered.description,
                                       location: Location(file: file, byteOffset: ByteCount(0)))
        #expect(!violation.reason.hasSuffix("."))
    }

    @Test
    func rejectsForeignExtensionsOnLeafKitTypes() {
        let foreign: [String: any SourceKitRepresentable] = [
            "key.modulename": "Foreign",
            "key.name": "string(_:)",
            "key.usr": "s:7LeafKit0A4DataV7ForeignE6stringExample",
        ]
        let leaf: [String: any SourceKitRepresentable] = [
            "key.modulename": "LeafKit",
            "key.name": "string(_:)",
            "key.usr": "s:7LeafKit0A4DataV6stringExample",
        ]
        #expect(!UnsafeLeafTagDefaultRule.isLeafKit(foreign, name: "string(_:)"))
        #expect(UnsafeLeafTagDefaultRule.isLeafKit(leaf, name: "string(_:)"))
    }

    @Test
    func recognizesDirectArgumentReturn() {
        let source = """
            struct RawTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            """
        let visitor = UnsafeLeafTagDefaultVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.count == 1)
    }

    @Test
    func ignoresNonWitnessOverloads() {
        let source = """
            struct Tag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string("safe") }
                func render(_ ctx: LeafContext) async throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
                static func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            """
        let visitor = UnsafeLeafTagDefaultVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.isEmpty)
    }

    @Test
    func recognizesOnlyFalseDefaultRegistrationShapes() {
        let source = """
            struct Tag: UnsafeUnescapedLeafTag {
                let enabled: Bool
                init(enabled: Bool = false) { self.enabled = enabled }
                func render(_ context: LeafContext) throws -> LeafData {
                    if enabled { return LeafData.string("safe constant") }
                    return LeafData.string(context.parameters[2].string)
                }
            }
            func registrations() {
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
                _ = LeafRenderer(configuration: c, tags: ["x": Tag(enabled: false)], sources: s, eventLoop: e)
                _ = LeafRenderer(configuration: c, tags: ["x": Tag(enabled: true)], sources: s, eventLoop: e)
                _ = LeafRenderer(configuration: c, tags: tags, sources: s, eventLoop: e)
            }
            func afterReturn() {
                return;
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterGuard(_ enabled: Bool) {
                guard enabled else { return }
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterConditionalReturn(_ enabled: Bool) {
                if enabled { return }
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterUnknownCall() {
                mayExit()
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterTrue() {
                if true { return }
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func deferred() {
                discard(LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e))
            }
            func outer() {
                if false {
                    func inner() {
                        _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
                    }
                }
            }
            """
        let visitor = LeafDefaultRegistrationVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.tags.count == 1)
        #expect(visitor.registrations.count == 1)
        let registrationStart = source.range(of: "registrations()")!.lowerBound
        let registrationOffset = source[..<registrationStart].utf8.count
        #expect(visitor.registrations.first?.function.utf8Offset == registrationOffset)
    }

    @Test
    func rejectsShadowedOrDynamicRegistrationPaths() {
        let source = """
            struct Shadowed: UnsafeUnescapedLeafTag {
                let enabled: Bool
                init(enabled: Bool = false) { self.enabled = other }
                func render(_ input: LeafContext) throws -> LeafData {
                    if enabled { return LeafData.string("safe") }
                    return LeafData.string(input.parameters[3].string)
                }
            }
            struct Dynamic: UnsafeUnescapedLeafTag {
                let enabled: Bool
                init(enabled: Bool = false) { self.enabled = enabled }
                func render(_ input: LeafContext) throws -> LeafData {
                    if enabled { return LeafData.string(other()) }
                    return LeafData.string(input.parameters[3].string)
                }
            }
            """
        let visitor = LeafDefaultRegistrationVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.tags.isEmpty)
    }

    // swiftlint:disable line_length
    @Test(arguments: [
        "struct Tag: LeafTag { func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string(ctx.parameters[0].string) } }",
        "struct Tag: UnsafeUnescapedLeafTag { func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string(encode(ctx.parameters[0].string)) } }",
        "struct Tag: UnsafeUnescapedLeafTag { func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string(\"safe\") } }",
        "struct Tag: UnsafeUnescapedLeafTag { func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string(other.parameters[0].string) } }",
    ])
    func ignoresUnprovenReturns(source: String) {
        let visitor = UnsafeLeafTagDefaultVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.isEmpty)
    }
    // swiftlint:enable line_length
    #if os(macOS)
    // Keep the real-module symbol checks and their shared fixture together.
    // swiftlint:disable function_body_length
    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"] != nil))
    func realLeafKitDirectTag() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let directory = URL.cwd
        let path = directory.appending(path: "UnsafeLeafTagProbe.swift")
        let source = """
            import LeafKit
            struct UnsafeTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            struct FixedTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string("fixed") }
            }
            struct AsyncTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string("fixed") }
                func render(_ ctx: LeafContext) async throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            struct EscapedTag: LeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            struct FixedOtherTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string("fixed")
                }
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "UnsafeLeafTagProbe",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            path.path,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        let range = try #require(source.range(of: "UnsafeTag:"))
        let response = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let usr = try #require(response["key.usr"] as? String)
        let asyncRange = try #require(source.range(of: "AsyncTag:"))
        let asyncResponse = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(source[..<asyncRange.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let asyncUSR = try #require(asyncResponse["key.usr"] as? String)
        func tagUSR(_ tag: String) throws -> String {
            let range = try #require(source.range(of: tag))
            let response = try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
            return try #require(response["key.usr"] as? String)
        }
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        var rule = UnsafeLeafTagDefaultRule()
        try rule.configuration.apply(configuration: [
            "html_default_registered_tag_usrs": [
                usr,
                asyncUSR,
                try tagUSR("EscapedTag:"),
                try tagUSR("FixedOtherTag:"),
            ],
        ])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        #expect(findings.count == 1)
        #expect(findings.first?.location.line == 4)
        #expect(UnsafeLeafTagDefaultRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }
    // swiftlint:enable function_body_length
    private var registrationFixture: String {
        """
            import LeafKit
            import NIOCore
            struct Tag: UnsafeUnescapedLeafTag {
                let escape: Bool
                init(escape: Bool = false) { self.escape = escape }
                func render(_ ctx: LeafContext) throws -> LeafData {
                    if escape { return LeafData.string("fixed") }
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            func registrations(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop) {
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
                _ = LeafRenderer(configuration: c, tags: ["x": Tag(escape: false)], sources: s, eventLoop: e)
                _ = LeafRenderer(configuration: c, tags: ["x": Tag(escape: true)], sources: s, eventLoop: e)
            }
            func neverCalled(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop) {
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterReturn(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop) {
                return ()
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterGuard(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop, _ enabled: Bool) {
                guard enabled else { return }
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterConditionalReturn(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop,
                                        _ enabled: Bool) {
                if enabled { return }
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func afterTrue(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop) {
                if true { return }
                _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
            }
            func discard(_ renderer: @autoclosure () -> LeafRenderer) {}
            func deferred(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop) {
                discard(LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e))
            }
            func outer(_ c: LeafConfiguration, _ s: LeafSources, _ e: any EventLoop) {
                if false {
                    func inner() {
                        _ = LeafRenderer(configuration: c, tags: ["x": Tag()], sources: s, eventLoop: e)
                    }
                    inner()
                }
            }
            """
    }

    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"] != nil))
    func realRendererDefaultAndExplicitEscape() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let source = registrationFixture
        let path = URL.cwd.appending(path: "LeafRegistrationProbe.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "LeafRegistrationProbe",
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").path,
            path.path,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        let range = try #require(source.range(of: "Tag: Unsafe"))
        let info = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let usr = try #require(info["key.usr"] as? String)
        func functionUSR(_ name: String) throws -> String {
            let range = try #require(source.range(of: name + "("))
            let response = try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
            return try #require(response["key.usr"] as? String)
        }
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let active = try functionUSR("registrations")
        let rule = try UnsafeLeafTagDefaultRule(configuration: [
            "html_default_registered_tag_usrs": [usr],
            "production_registration_usrs": [active],
        ])
        #expect(rule.validate(file: file, compilerArguments: arguments).count == 1)
        let unconfigured = try UnsafeLeafTagDefaultRule(configuration: [
            "html_default_registered_tag_usrs": [usr],
        ])
        #expect(unconfigured.validate(file: file, compilerArguments: arguments).isEmpty)
        for blocked in ["afterReturn", "afterTrue", "afterGuard", "afterConditionalReturn", "deferred", "inner"] {
            let blockedRule = try UnsafeLeafTagDefaultRule(configuration: [
                "html_default_registered_tag_usrs": [usr],
                "production_registration_usrs": [try functionUSR(blocked)],
            ])
            #expect(blockedRule.validate(file: file, compilerArguments: arguments).isEmpty)
        }
        #expect(UnsafeLeafTagDefaultRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }
    #endif
}
