import Foundation
import SwiftSyntax
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

struct UnsafeLeafRenderFallbackRuleTests {
    @Test
    func candidateRequiresDirectGuardAndConditionalFallback() {
        let source = """
            struct Tag: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            struct Always: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(escape(text))
                }
            }
            struct Dead: UnsafeUnescapedLeafTag {
                let escapeEnabled = true
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            struct InitConstant: UnsafeUnescapedLeafTag {
                let escapeEnabled: Bool
                init() { escapeEnabled = true }
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            struct AsyncOverload: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) async throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            struct Overloaded: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(other ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
                static func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            """
        let visitor = LeafRenderFallbackVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 1)
    }

    @Test
    func directHelperAndUnreachableBranches() throws {
        let source = """
            struct Tag: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if false { return .string(text) }
                    func raw(_ value: String) -> LeafData { return .string(value) }
                    if false { return .string(text) }
                    if escapeEnabled { return .string(escape(text)) }
                    return raw(text)
                }
            }
            struct Dead: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    return .string("")
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            struct Safe: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    func raw(_ value: String) -> LeafData { return .string(escape(value)) }
                    if escapeEnabled { return .string(escape(text)) }
                    return raw(text)
                }
            }
            """
        let visitor = LeafRenderFallbackVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 1)
        let candidate = try #require(visitor.candidates.first)
        let helper = try #require(candidate.helper)
        func offset(_ needle: String) throws -> Int {
            let start = try #require(source.range(of: needle)?.lowerBound)
            return source[..<start].utf8.count
        }
        #expect(candidate.rawFactory.utf8Offset == (try offset("string(value)")))
        #expect(candidate.encoder.utf8Offset == (try offset("escape(text)")))
        #expect(helper.declaration.utf8Offset == (try offset("raw(_ value")))
        #expect(helper.call.utf8Offset == (try offset("raw(text)")))
    }

    @Test
    func mutableBooleanDefaultDoesNotProveFallbackReachability() {
        let source = """
            struct Tag: UnsafeUnescapedLeafTag {
                var escapeEnabled: Bool = true
                func render(_ ctx: LeafContext) throws -> LeafData {
                    guard let text = ctx.parameters.first?.string else { return .string("") }
                    if escapeEnabled { return .string(escape(text)) }
                    return .string(text)
                }
            }
            """
        let visitor = LeafRenderFallbackVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 1)
    }
}
