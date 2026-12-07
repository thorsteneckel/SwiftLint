import Foundation
import SourceKittenFramework
import SwiftParser
import SwiftSyntax
import Testing

@testable import SwiftLintBuiltInRules

struct RedundantCryptoSwiftDigestRuleTests {
    @Test(arguments: ["text", "\"\"", "\"Grüße\"", "makeText()"])
    func findsDirectChain(receiver: String) throws {
        let source = "\(receiver).bytes.sha256().toHexString()"
        let visitor = CryptoSwiftDigestVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        let candidate = try #require(visitor.candidates.first)
        #expect(visitor.candidates.count == 1)
        var rewritten = Array(source.utf8)
        rewritten.replaceSubrange(candidate.start..<candidate.end, with: ".sha256()".utf8)
        #expect(String(bytes: rewritten, encoding: .utf8) == "\(receiver).sha256()")
    }

    @Test(arguments: [
        "bytes.sha256().toHexString()",
        "text.bytes.reversed().sha256().toHexString()",
        "text.bytes.sha256().toHexString(uppercase: true)",
        "text.bytes.sha256().map { $0 }.toHexString()",
    ])
    func ignoresOtherChains(source: String) {
        let visitor = CryptoSwiftDigestVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.isEmpty)
    }

    @Test
    func requiresCryptoSwiftSymbolIdentity() {
        let real: [String: any SourceKitRepresentable] = [
            "key.usr": "s:SS11CryptoSwiftE6sha256SSyF",
            "key.name": "sha256()",
            "key.modulename": "CryptoSwift",
        ]
        let shadow: [String: any SourceKitRepresentable] = [
            "key.usr": "s:SS7MyAppE6sha256SSyF",
            "key.name": "sha256()",
            "key.modulename": "MyApp",
        ]
        #expect(RedundantCryptoSwiftDigestRule.isCryptoSwift(real, symbol: "6sha256"))
        #expect(!RedundantCryptoSwiftDigestRule.isCryptoSwift(shadow, symbol: "6sha256"))
        #expect(!RedundantCryptoSwiftDigestRule.isCryptoSwift([:], symbol: "6sha256"))
    }
}
