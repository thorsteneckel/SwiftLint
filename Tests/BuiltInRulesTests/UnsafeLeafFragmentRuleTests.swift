import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct UnsafeLeafFragmentRuleTests {
    private func candidates(_ body: String, protocolName: String = "UnsafeUnescapedLeafTag") -> Int {
        let source = """
            struct Tag: \(protocolName) {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string(\(body))
                }
            }
            """
        let file = SwiftLintFile(contents: source)
        guard let tree = file.foldedSyntaxTree else { return 0 }
        let visitor = UnsafeLeafFragmentVisitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        return visitor.candidates.count
    }

    @Test
    func findsDirectUncheckedFragment() {
        #expect(candidates("\"<p>\" + ctx.parameters[0].string! + \"</p>\"") == 1)
        #expect(candidates("\"<a title='\" + ctx.parameters[0].string! + \"'>x</a>\"") == 1)
        #expect(candidates("\"<script>run('\" + ctx.parameters[0].string! + \"')</script>\"") == 1)
    }

    @Test
    func skipsEscapedIndirectOrOrdinaryTagOutput() {
        #expect(candidates("\"<p>\" + escape(ctx.parameters[0].string!) + \"</p>\"") == 0)
        #expect(candidates("\"<p>\" + trusted(ctx.parameters[0].string!) + \"</p>\"") == 0)
        // An unknown HTML-text encoder does not prove attribute or script safety.
        // These indirect expressions remain unanalysed, rather than being classified as safe.
        #expect(candidates("\"<a title='\" + htmlTextEscape(ctx.parameters[0].string!) + \"'>x</a>\"") == 0)
        #expect(candidates("\"<script>run('\" + htmlTextEscape(ctx.parameters[0].string!) + \"')</script>\"") == 0)
        #expect(candidates("\"<p>fixed</p>\"") == 0)
        #expect(candidates("\"<p>\" + other.parameters[0].string! + \"</p>\"") == 0)
        #expect(candidates("\"<p>\" + ctx.parameters[0].string! + \"</p>\"", protocolName: "LeafTag") == 0)
    }

    @Test
    func recognizesOnlySimpleEncodedInterpolationTemplates() {
        #expect(candidates(#""<script>\(htmlTextEscape(ctx.parameters[0].string!))</script>""#) == 1)
        #expect(candidates(#""<a title='\(htmlTextEscape(ctx.parameters[0].string!))'></a>""#) == 1)
        #expect(candidates(#""Before <script>\(htmlTextEscape(ctx.parameters[0].string!))</script> after""#) == 1)
        #expect(candidates(#""<span data-value='\(htmlTextEscape(ctx.parameters[0].string!))'>text</span>""#) == 1)
        #expect(candidates(#""<p>\(htmlTextEscape(ctx.parameters[0].string!))</p>""#) == 0)
        #expect(candidates(#""<span data-value='\(htmlTextEscape(ctx.parameters[0].string!))"></span>""#) == 0)
        #expect(candidates(#""<span data-value='\(htmlTextEscape(ctx.parameters[0].string!))'></div>""#) == 0)
        #expect(candidates(#""<script>\(htmlTextEscape(ctx.parameters[0].string!))</script><p>text</p>""#) == 0)
        #expect(candidates(#""<!-- <script>\(htmlTextEscape(ctx.parameters[0].string!))</script> -->""#) == 0)
        #expect(candidates(#""<script>\(htmlTextEscape(ctx.parameters[0].string!))\(other)</script>""#) == 0)
        #expect(candidates(#""<script>\(htmlTextEscape(other.parameters[0].string!))</script>""#) == 0)
    }

    @Test
    func distinguishesPlainAndSensitiveAttributes() {
        #expect(UnsafeLeafFragmentVisitor.simpleContext(prefix: "<a title='", suffix: "'></a>") == .attribute)
        #expect(UnsafeLeafFragmentVisitor.simpleContext(prefix: "<a ALT='", suffix: "'></a>") == .attribute)
        #expect(UnsafeLeafFragmentVisitor.simpleContext(
            prefix: "<a onclick='", suffix: "'></a>"
        ) == .sensitiveAttribute)
        #expect(UnsafeLeafFragmentVisitor.simpleContext(prefix: "<a href='", suffix: "'></a>") == .sensitiveAttribute)
        #expect(UnsafeLeafFragmentVisitor.simpleContext(prefix: "<a style='", suffix: "'></a>") == .sensitiveAttribute)
        #expect(UnsafeLeafFragmentVisitor.simpleContext(prefix: "<a data-x='", suffix: "'></a>") == .sensitiveAttribute)
    }

    @Test
    func skipsGuardedOrDelegatedReturnsWithoutProof() throws {
        let source = """
            struct Tag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters[0].string else { return LeafData.string("") }
                    return LeafData.string("<p>" + text + "</p>")
                }
            }
            """
        let file = SwiftLintFile(contents: source)
        let tree = try #require(file.foldedSyntaxTree)
        let visitor = UnsafeLeafFragmentVisitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        #expect(visitor.candidates.isEmpty)
    }

    @Test
    func skipsStaticAndAsyncOverloads() {
        let source = #"""
            struct Tag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData { return LeafData.string("safe") }
                func render(_ ctx: LeafContext) async throws -> LeafData {
                    return LeafData.string("<p>" + ctx.parameters[0].string! + "</p>")
                }
                static func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string("<script>\(encode(ctx.parameters[0].string!))</script>")
                }
            }
            """#
        let file = SwiftLintFile(contents: source)
        let visitor = UnsafeLeafFragmentVisitor(viewMode: .sourceAccurate)
        if let tree = file.foldedSyntaxTree {
            visitor.walk(tree)
        }
        #expect(visitor.candidates.isEmpty)
    }

    #if os(macOS)
    // Keep real LeafKit symbols and all encoder-context assertions on one fixture.
    // swiftlint:disable function_body_length
    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"] != nil))
    func realLeafKitAnalyzerFindsUncheckedFragment() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_LEAFKIT_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let directory = URL.cwd
        let path = directory.appending(path: "UnsafeLeafFragmentProbe.swift")
        // This escape is part of the Swift source being compiled by the fixture.
        // swiftlint:disable redundant_string_escape
        let source = """
            import Foundation
            import LeafKit
            func htmlTextEscape(_ value: String) -> String {
                value.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: "'", with: "&#39;")
                    .replacingOccurrences(of: "\\\"", with: "&quot;")
            }
            struct EncodedTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string("<script>\\(htmlTextEscape(ctx.parameters[0].string!))</script>")
                }
            }
            struct UnsafeTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return LeafData.string("<p>" + ctx.parameters[0].string! + "</p>")
                }
            }
            struct AttributeTag: UnsafeUnescapedLeafTag {
                func render(_ attributeContext: LeafContext) throws -> LeafData {
                    return LeafData.string("<a title='\\(htmlTextEscape(attributeContext.parameters[0].string!))'></a>")
                }
            }
            struct ClickTag: UnsafeUnescapedLeafTag {
                func render(_ clickContext: LeafContext) throws -> LeafData {
                    return LeafData.string("<a onclick='\\(htmlTextEscape(clickContext.parameters[0].string!))'></a>")
                }
            }
            struct URLTag: UnsafeUnescapedLeafTag {
                func render(_ urlContext: LeafContext) throws -> LeafData {
                    return LeafData.string("<a href='\\(htmlTextEscape(urlContext.parameters[0].string!))'></a>")
                }
            }
            struct StyleTag: UnsafeUnescapedLeafTag {
                func render(_ styleContext: LeafContext) throws -> LeafData {
                    return LeafData.string("<a style='\\(htmlTextEscape(styleContext.parameters[0].string!))'></a>")
                }
            }
            struct AsyncTag: UnsafeUnescapedLeafTag {
                func render(_ ctx: LeafContext) throws -> LeafData { LeafData.string("safe") }
                func render(_ ctx: LeafContext) async throws -> LeafData {
                    LeafData.string("<p>" + ctx.parameters[0].string! + "</p>")
                }
            }
            """
        // swiftlint:enable redundant_string_escape
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "UnsafeLeafFragmentProbe",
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
        func cursor(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
        }
        let tag = try cursor("UnsafeTag:")
        let context = try cursor("ctx: LeafContext) throws -> LeafData {\n        return LeafData.string(\"<p>")
        let tagUSR = try #require(tag["key.usr"] as? String)
        let contextUSR = try #require(context["key.usr"] as? String)
        let encodedTagUSR = try #require(cursor("EncodedTag:")["key.usr"] as? String)
        let encodedContextUSR = try #require(cursor("ctx: LeafContext")["key.usr"] as? String)
        let encoderUSR = try #require(cursor("htmlTextEscape(_")["key.usr"] as? String)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        var rule = UnsafeLeafFragmentRule()
        try rule.configuration.apply(configuration: ["html_tag_usrs": [tagUSR], "external_context_usrs": [contextUSR]])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        #expect(findings.count == 1)
        let rawLine = try #require(source.components(separatedBy: "\n").firstIndex { $0.contains("<p>\"") }) + 1
        #expect(findings.first?.location.line == rawLine)
        var encodedRule = UnsafeLeafFragmentRule()
        try encodedRule.configuration.apply(configuration: [
            "html_tag_usrs": [encodedTagUSR],
            "external_context_usrs": [encodedContextUSR],
            "html_text_encoder_usrs": [encoderUSR],
        ])
        #expect(encodedRule.validate(file: file, compilerArguments: arguments).count == 1)
        var unknownEncoder = UnsafeLeafFragmentRule()
        try unknownEncoder.configuration.apply(configuration: [
            "html_tag_usrs": [encodedTagUSR],
            "external_context_usrs": [encodedContextUSR],
        ])
        #expect(unknownEncoder.validate(file: file, compilerArguments: arguments).isEmpty)
        let attributeTagUSR = try #require(cursor("AttributeTag:")["key.usr"] as? String)
        let attributeContextUSR = try #require(cursor("attributeContext: LeafContext")["key.usr"] as? String)
        let baseOptions: [String: Any] = [
            "html_tag_usrs": [attributeTagUSR],
            "external_context_usrs": [attributeContextUSR],
            "html_text_encoder_usrs": [encoderUSR],
        ]
        let attributeReview = try UnsafeLeafFragmentRule(configuration: baseOptions)
        #expect(attributeReview.validate(file: file, compilerArguments: arguments).count == 1)
        var attributeSafe = baseOptions
        attributeSafe["html_attribute_encoder_usrs"] = [encoderUSR]
        #expect(try UnsafeLeafFragmentRule(configuration: attributeSafe)
            .validate(file: file, compilerArguments: arguments).isEmpty)
        for (tagName, contextName) in [
            ("ClickTag:", "clickContext: LeafContext"),
            ("URLTag:", "urlContext: LeafContext"),
            ("StyleTag:", "styleContext: LeafContext"),
        ] {
            let options: [String: Any] = [
                "html_tag_usrs": [try #require(cursor(tagName)["key.usr"] as? String)],
                "external_context_usrs": [try #require(cursor(contextName)["key.usr"] as? String)],
                "html_text_encoder_usrs": [encoderUSR],
                "html_attribute_encoder_usrs": [encoderUSR],
            ]
            #expect(try UnsafeLeafFragmentRule(configuration: options)
                .validate(file: file, compilerArguments: arguments).count == 1)
        }
        var wrongContext = baseOptions
        wrongContext["html_script_encoder_usrs"] = [encoderUSR]
        #expect(try UnsafeLeafFragmentRule(configuration: wrongContext)
            .validate(file: file, compilerArguments: arguments).count == 1)
        var scriptSafe: [String: Any] = [
            "html_tag_usrs": [encodedTagUSR],
            "external_context_usrs": [encodedContextUSR],
            "html_text_encoder_usrs": [encoderUSR],
        ]
        scriptSafe["html_script_encoder_usrs"] = [encoderUSR]
        #expect(try UnsafeLeafFragmentRule(configuration: scriptSafe)
            .validate(file: file, compilerArguments: arguments).isEmpty)
        let asyncTag = try #require(source.range(of: "AsyncTag:"))
        let synchronousContext = try #require(
            source.range(of: "ctx: LeafContext", range: asyncTag.upperBound..<source.endIndex)
        )
        let asyncContext = try #require(
            source.range(of: "ctx: LeafContext", range: synchronousContext.upperBound..<source.endIndex)
        )
        let asyncInfo = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(source[..<asyncContext.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let asyncRule = try UnsafeLeafFragmentRule(configuration: [
            "html_tag_usrs": [try #require(cursor("AsyncTag:")["key.usr"] as? String)],
            "external_context_usrs": [try #require(asyncInfo["key.usr"] as? String)],
        ])
        #expect(asyncRule.validate(file: file, compilerArguments: arguments).isEmpty)
        #expect(UnsafeLeafFragmentRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }
    // swiftlint:enable function_body_length
    #endif
}
