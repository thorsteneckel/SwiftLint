import Foundation
import SourceKittenFramework
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

/// Flags for a real, prebuilt LeafKit module and transitive dependencies as a JSON string array.
@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct LeafRenderBranchSymbolProbeTests {
    #if os(macOS)
    // Keep the cross-rule symbol probe and its shared fixture together.
    // swiftlint:disable function_body_length
    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"] != nil))
    func realLeafRenderPaths() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"])
        let data = try #require(flags.data(using: .utf8))
        let moduleArguments = try JSONDecoder().decode([String].self, from: data)
        let directory = URL.cwd
        let path = directory.appending(path: "LeafRenderProbe.swift")
        let source = """
            import Foundation
            import LeafKit

            func encodeForHTMLText(_ value: String) -> String {
                value.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
            }

            struct DirectTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string(ctx.parameters[0].string)
                }
            }
            struct FragmentTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string("<p>" + ctx.parameters[0].string! + "</p>")
                }
            }
            struct BranchTag: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(encodeForHTMLText(text)) }
                    return .string(text)
                }
            }
            struct HelperTag: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if false { return .string(text) }
                    func raw(_ value: String) -> LeafData { return .string(value) }
                    if false { return .string(text) }
                    if escapeEnabled { return .string(encodeForHTMLText(text)) }
                    return raw(text)
                }
            }
            struct SafeHelperTag: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    func raw(_ value: String) -> LeafData { return .string(encodeForHTMLText(value)) }
                    if escapeEnabled { return .string(encodeForHTMLText(text)) }
                    return raw(text)
                }
            }
            struct AlwaysEncoded: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    return .string(encodeForHTMLText(text))
                }
            }
            struct FixedTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData { return .string("fixed") }
            }
            struct DeadTag: UnsafeUnescapedLeafTag {
                let escapeEnabled: Bool = true
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(encodeForHTMLText(text)) }
                    return .string(text)
                }
            }
            struct EscapedTag: LeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    return .string(text)
                }
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "LeafRenderProbe",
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
        func cursorInfo(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
        }
        let unsafeTag = try cursorInfo("UnsafeUnescapedLeafTag")
        let context = try cursorInfo("LeafContext")
        #expect((unsafeTag["key.modulename"] as? String)?.hasPrefix("LeafKit") == true)
        #expect((context["key.modulename"] as? String)?.hasPrefix("LeafKit") == true)
        #expect((unsafeTag["key.usr"] as? String)?.isEmpty == false)
        #expect((context["key.usr"] as? String)?.isEmpty == false)
        func usr(_ needle: String, delta: Int = 0, occurrence: Int = 0) throws -> String {
            var start = source.startIndex
            var selected: Range<String.Index>?
            for _ in 0...occurrence {
                let range = try #require(source.range(of: needle, range: start..<source.endIndex))
                selected = range
                start = range.upperBound
            }
            let range = try #require(selected)
            let offset = source[..<range.lowerBound].utf8.count + delta
            let info = try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: arguments
            ).sendIfNotDisabled()
            return try #require(info["key.usr"] as? String)
        }
        let rule = try UnsafeLeafRenderFallbackRule(configuration: [
            "html_tag_usrs": [
                try usr("BranchTag"),
                try usr("HelperTag"),
                try usr("SafeHelperTag"),
                try usr("AlwaysEncoded"),
                try usr("FixedTag"),
                try usr("DeadTag"),
                try usr("EscapedTag"),
            ],
            "html_text_encoder_usrs": [try usr("encodeForHTMLText")],
            "unsafe_tag_protocol_usr": try usr("UnsafeUnescapedLeafTag"),
            "context_parameters_usr": try usr("parameters.first?.string"),
            "leafdata_string_property_usr": try usr("parameters.first?.string", delta: "parameters.first?.".utf8.count),
            "leafdata_string_factory_usr": try usr("string(encodeForHTMLText"),
        ])
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let visitor = LeafRenderFallbackVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        #expect(visitor.candidates.count == 2)
        func candidateSymbol(_ position: AbsolutePosition) throws -> [String: any SourceKitRepresentable] {
            try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: arguments
            ).sendIfNotDisabled()
        }
        for candidate in visitor.candidates {
            let tag = try candidateSymbol(candidate.tag)
            #expect(rule.configuration.htmlTagUSRs.contains(try #require(tag["key.usr"] as? String)))
            let checks: [(AbsolutePosition, String, String)] = [
                (candidate.protocolName, rule.configuration.unsafeTagProtocolUSR, "LeafKit"),
                (candidate.parameters, rule.configuration.contextParametersUSR, "LeafKit"),
                (candidate.property, rule.configuration.leafDataStringPropertyUSR, "LeafKit"),
                (candidate.encodedFactory, rule.configuration.leafDataStringFactoryUSR, "LeafKit"),
                (candidate.rawFactory, rule.configuration.leafDataStringFactoryUSR, "LeafKit"),
            ]
            for (position, expectedUSR, expectedModule) in checks {
                let info = try candidateSymbol(position)
                #expect(info["key.usr"] as? String == expectedUSR)
                #expect(info["key.modulename"] as? String == expectedModule)
            }
            let encoder = try candidateSymbol(candidate.encoder)
            #expect(rule.configuration.htmlTextEncoderUSRs.contains(try #require(encoder["key.usr"] as? String)))
            if let helper = candidate.helper {
                let declared = try candidateSymbol(helper.declaration)
                let called = try candidateSymbol(helper.call)
                #expect(try #require(declared["key.usr"] as? String) == #require(called["key.usr"] as? String))
                #expect(try tag["key.usr"] as? String == usr("HelperTag"))
            }
        }
        #expect(visitor.candidates.contains { $0.helper != nil })
        let violations = rule.validate(file: file, compilerArguments: arguments)
        #expect(violations.count == 2)
        func findingLocation(_ snippet: String) throws -> Location {
            let range = try #require(source.range(of: snippet))
            let member = try #require(source.range(of: "string", options: .backwards, range: range))
            return Location(file: file, byteOffset: ByteCount(source[..<member.lowerBound].utf8.count))
        }
        let branchLocation = try findingLocation("return .string(text)")
        let helperLocation = try findingLocation("func raw(_ value: String) -> LeafData { return .string(value) }")
        #expect(violations.map(\.location) == [branchLocation, helperLocation])
        let fallback = try #require(source.range(of: "return .string(text)"))
        let expectedLine = source[..<fallback.lowerBound].filter { $0 == "\n" }.count + 1
        #expect(violations.first?.location.line == expectedLine)
        let helper = try #require(source.range(of: "func raw(_ value: String) -> LeafData { return .string(value) }"))
        let helperLine = source[..<helper.lowerBound].filter { $0 == "\n" }.count + 1
        #expect(violations.last?.location.line == helperLine)
        _ = try #require(RuleRegistry.shared.rule(forID: "unsafe_leaf_tag_default"))
        _ = try #require(RuleRegistry.shared.rule(forID: "unsafe_leaf_fragment"))
        _ = try #require(RuleRegistry.shared.rule(forID: "unsafe_leaf_render_fallback"))
        if let defaultType = RuleRegistry.shared.rule(forID: "unsafe_leaf_tag_default"),
           let fragmentType = RuleRegistry.shared.rule(forID: "unsafe_leaf_fragment"),
           RuleRegistry.shared.rule(forID: "unsafe_leaf_render_fallback") != nil {
            let defaultRule = try #require(try defaultType.init(configuration: [
                "html_default_registered_tag_usrs": [
                    try usr("DirectTag"),
                    try usr("FragmentTag"),
                    try usr("BranchTag"),
                    try usr("HelperTag"),
                ],
            ]) as? any AnalyzerRule)
            let fragmentRule = try #require(try fragmentType.init(configuration: [
                "html_tag_usrs": [
                    try usr("DirectTag"),
                    try usr("FragmentTag"),
                    try usr("BranchTag"),
                    try usr("HelperTag"),
                ],
                "external_context_usrs": [
                    try usr("ctx: LeafContext", occurrence: 1),
                    try usr("ctx: LeafContext", occurrence: 3),
                ],
            ]) as? any AnalyzerRule)
            let defaults = defaultRule.validate(file: file, compilerArguments: arguments)
            let fragments = fragmentRule.validate(file: file, compilerArguments: arguments)
            let all = defaults + fragments + violations
            let directLocation = try findingLocation("return LeafData.string(ctx.parameters[0].string)")
            let fragmentLocation = try findingLocation(
                "return LeafData.string(\"<p>\" + ctx.parameters[0].string! + \"</p>\")"
            )
            #expect(defaults.map(\.location) == [directLocation])
            #expect(fragments.map(\.location) == [fragmentLocation])
            #expect(all.count == 4)
            #expect(Set(all.compactMap(\.location.line)).count == 4)
        }
    }
    // swiftlint:enable function_body_length
    #endif
}
