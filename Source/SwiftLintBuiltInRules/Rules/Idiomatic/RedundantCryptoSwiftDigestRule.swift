import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantCryptoSwiftDigestRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_cryptoswift_digest",
        name: "Redundant CryptoSwift Digest Conversion",
        description: "Review redundant byte and hexadecimal conversions around a CryptoSwift SHA-256 digest",
        kind: .idiomatic,
        nonTriggeringExamples: #examples(["let digest = bytes.sha256().toHexString()"]),
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !compilerArguments.isEmpty else { return [] }
        let visitor = CryptoSwiftDigestVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            let source = Array(file.contents.utf8)
            guard candidate.end <= source.count, candidate.start <= candidate.end else { return nil }
            var rewritten = source
            rewritten.replaceSubrange(candidate.start..<candidate.end, with: ".sha256()".utf8)
            guard let replacement = String(bytes: rewritten, encoding: .utf8) else { return nil }
            let offsets = [candidate.bytes, candidate.digest, candidate.hex]
            let expected = ["5bytes", "6sha256", "11toHexString"]
            for (offset, symbol) in zip(offsets, expected) {
                guard let response = try? Request.cursorInfoWithoutSymbolGraph(
                    file: path.filepath, offset: ByteCount(offset), arguments: compilerArguments
                ).sendIfNotDisabled(), Self.isCryptoSwift(response, symbol: symbol) else { return nil }
                if symbol == "5bytes", let usr = response["key.usr"] as? String,
                   !usr.contains("SS11CryptoSwiftE5bytes") {
                    return nil
                }
            }
            guard path.withSafelyTypeCheckedBuffer(contents: replacement, compilerArguments: compilerArguments,
                                                   check: { virtual, arguments in
                    guard let response = try? Request.cursorInfoWithoutSymbolGraph(
                        file: virtual.filepath, offset: ByteCount(candidate.start + 1), arguments: arguments
                    ).sendIfNotDisabled(), Self.isCryptoSwift(response, symbol: "6sha256"),
                    let usr = response["key.usr"] as? String else { return false }
                    return usr.contains("SS11CryptoSwiftE")
                }) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.bytes)))
        }
    }

    static func isCryptoSwift(_ response: [String: any SourceKitRepresentable], symbol: String) -> Bool {
        guard let module = response["key.modulename"] as? String, module == "CryptoSwift",
              let usr = response["key.usr"] as? String, usr.contains("11CryptoSwift"),
              let name = response["key.name"] as? String else { return false }
        let expectedNames = ["5bytes": "bytes", "6sha256": "sha256()", "11toHexString": "toHexString()"]
        return name == expectedNames[symbol] && usr.contains(symbol)
    }
}

final class CryptoSwiftDigestVisitor: SyntaxVisitor {
    struct Candidate {
        let start: Int
        let end: Int
        let bytes: Int
        let digest: Int
        let hex: Int
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard node.arguments.isEmpty, node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
              let hex = node.calledExpression.as(MemberAccessExprSyntax.self),
              hex.declName.baseName.text == "toHexString",
              let digestCall = hex.base?.as(FunctionCallExprSyntax.self),
              digestCall.arguments.isEmpty, digestCall.trailingClosure == nil,
              digestCall.additionalTrailingClosures.isEmpty,
              let digest = digestCall.calledExpression.as(MemberAccessExprSyntax.self),
              digest.declName.baseName.text == "sha256",
              let bytes = digest.base?.as(MemberAccessExprSyntax.self),
              bytes.declName.baseName.text == "bytes", bytes.base != nil else { return }
        candidates.append(Candidate(start: bytes.period.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    end: node.endPositionBeforeTrailingTrivia.utf8Offset,
                                    bytes: bytes.declName.baseName.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    digest: digest.declName.baseName.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    hex: hex.declName.baseName.positionAfterSkippingLeadingTrivia.utf8Offset))
    }
}
