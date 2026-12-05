import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SSHHostKeyDecisionRule: AnalyzerRule {
    var configuration = SSHHostKeyDecisionConfiguration()

    static let description = RuleDescription(
        identifier: "ssh_host_key_decision",
        name: "SSH Host Key Decision",
        description: "Validate the NIOSSH server host key before confirming the key decision",
        rationale: """
            A NIOSSH client authenticates the server through its host-key delegate. Compare the key with a
            trusted source or obtain explicit user confirmation. A delegate whose observable paths all
            succeed on the supplied validation promise never rejects an unexpected key. This analyzer
            recognizes the package protocol requirement and NIOCore promise methods in the target's active
            compiler context. Review opaque helper calls and asynchronous decisions separately. A deliberately
            isolated test server may register just its validation method in test_validator_usrs.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            struct LocalKeyPolicy {
                let allowed: Set<String>
                func recognizes(_ fingerprint: String) -> Bool { allowed.contains(fingerprint) }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Methods(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let symbols = SSHHostKeySymbols(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.methods.compactMap { method in
            guard let body = method.body,
                  let parameter = symbols.promise(of: method, tests: configuration.testValidatorUSRs)
            else { return nil }
            let flow = SSHHostKeyDecisionFlow(recognizes: { symbols.isSuccess($0, of: parameter) },
                                              aliasesPromise: { symbols.refersToPromise($0, parameter: parameter) })
            guard flow.acceptsAll(body) else { return nil }
            let location = Location(file: file, position: method.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Methods: SyntaxVisitor {
        var methods = [FunctionDeclSyntax]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if node.name.text == "validateHostKey" {
                methods.append(node)
            }
        }
    }
}

private struct SSHHostKeySymbols {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants

    func promise(of method: FunctionDeclSyntax, tests: Set<String>) -> TokenSyntax? {
        let requirement = "s:6NIOSSH40NIOSSHClientServerAuthenticationDelegateP15validateHostKey"
        guard let info = cursor(method.name), let witness = info["key.usr"] as? String, !tests.contains(witness),
              let entries = info["key.overrides"] as? [[String: any SourceKitRepresentable]],
              entries.contains(where: { ($0["key.usr"] as? String)?.hasPrefix(requirement) == true }),
              let parameter = method.signature.parameterClause.parameters.last,
              parameter.firstName.text == "validationCompletePromise" else { return nil }
        return parameter.secondName ?? parameter.firstName
    }

    func isSuccess(_ call: FunctionCallExprSyntax, of parameter: TokenSyntax) -> Bool {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              refersToPromise(base, parameter: parameter), let info = cursor(member.declName.baseName),
              info["key.modulename"] as? String == "NIOCore", let usr = info["key.usr"] as? String,
              usr.hasPrefix("s:7NIOCore16EventLoopPromiseV") else { return false }
        if member.declName.baseName.text == "succeed" {
            let value = call.arguments.onlyElement?.expression.as(TupleExprSyntax.self)
            return call.arguments.isEmpty || value?.elements.isEmpty == true
        }
        guard member.declName.baseName.text == "completeWith", let argument = call.arguments.onlyElement,
              let success = argument.expression.as(FunctionCallExprSyntax.self),
              let name = success.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              let element = success.arguments.onlyElement?.expression.as(TupleExprSyntax.self),
              element.elements.isEmpty, let result = cursor(name), result["key.modulename"] as? String == "Swift"
        else { return false }
        return (result["key.usr"] as? String)?.hasPrefix("s:s6ResultO7success") == true
    }

    func refersToPromise(_ expression: ExprSyntax, parameter: TokenSyntax) -> Bool {
        var source = expression
        var seen = Set<Int>()
        while let name = source.as(DeclReferenceExprSyntax.self)?.baseName {
            if name.text == parameter.text, let value = cursor(name),
               path.matchesSourceKitFilePath(value["key.filepath"] as? String),
               value["key.offset"] as? Int64 == Int64(parameter.positionAfterSkippingLeadingTrivia.utf8Offset) {
                return true
            }
            guard let alias = constants.initializer(for: name, in: path, arguments: arguments),
                  seen.insert(alias.offset).inserted else { return false }
            source = alias.expression
        }
        return false
    }

    private func cursor(_ name: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}
