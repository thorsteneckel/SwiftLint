import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PreferDateNowRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_date_now",
        name: "Prefer Date Now",
        description: "Use Date.now to express a read of the current wall-clock time",
        rationale: """
            Foundation documents `Date.now` as equivalent to `Date()`. Spelling out the clock read
            can distinguish it from constructing a date from a timestamp. The analyzer checks that the
            property is available at the call site for the file's SDK and deployment target. Injected
            clocks, fixed dates and elapsed-time measurements have their own semantics.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet creation = Date(timeIntervalSince1970: 0)",
            "import Foundation\nfunc creation(now: () -> Date) -> Date { now() }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet creation = ↓Date()",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let positions = FoundationDateInitializers.positions(in: file, path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return positions.sorted().compactMap { position in
            guard let token = file.syntaxTree.token(at: position),
                  let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return nil }
            let callee = reference.parent?.as(MemberAccessExprSyntax.self).map(ExprSyntax.init) ?? ExprSyntax(reference)
            guard let call = callee.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == callee.id,
                  call.arguments.isEmpty, call.trailingClosure == nil,
                  verifiesProperty(for: call, bytes: bytes, path: path, arguments: compilerArguments) else {
                return nil
            }
            let location = Location(file: file, position: call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func verifiesProperty(
        for call: FunctionCallExprSyntax, bytes: [UInt8], path: URL, arguments: [String]
    ) -> Bool {
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        let receiver: String
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "init" {
            receiver = member.base?.trimmedDescription ?? ""
        } else {
            receiver = call.calledExpression.trimmedDescription
        }
        var changed = bytes
        changed.replaceSubrange(start..<end, with: (receiver + ".now").utf8)
        guard let source = String(bytes: changed, encoding: .utf8) else { return false }
        let offset = ByteCount(start + receiver.utf8.count + 1)
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: offset, arguments: inputs
            )
            guard let result = try? request.sendIfNotDisabled(),
                  let usr = result["key.usr"] as? String else { return false }
            return ["s:10Foundation4DateV3nowACvpZ", "s:20FoundationEssentials4DateV3nowACvpZ"].contains(usr)
        }
    }
}
