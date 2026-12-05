import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Find standard Array reductions whose value-type result is returned, passed on or read from a binding.
enum StandardArrayReduction {
    static func positions(
        in file: SwiftLintFile,
        seedLabel: String?,
        compilerArguments: [String],
        matching closureMatches: (ClosureExprSyntax, URL, [String]) -> Bool
    ) -> [AbsolutePosition] {
        guard let path = file.path else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard candidate.seed.label?.text == seedLabel,
                  let array = types[candidate.base], array.hasPrefix("Swift.Array<"),
                  let seed = types[candidate.seed.expression], isStandardValueType(seed),
                  types[candidate.call] == seed,
                  candidate.name.refersToStandardLibrarySymbol(
                      named: "reduce(" + (seedLabel ?? "_") + ":_:)", in: path, compilerArguments: compilerArguments
                  ), closureMatches(candidate.closure, path, compilerArguments),
                  candidate.resultIsUsed(reads: visitor.reads, path: path, arguments: compilerArguments)
            else { return nil }
            return candidate.name.positionAfterSkippingLeadingTrivia
        }
    }

    private static let scalarTypes = Set([
        "Bool",
        "String",
        "Character",
        "Int",
        "UInt",
        "Int8",
        "UInt8",
        "Int16",
        "UInt16",
        "Int32",
        "UInt32",
        "Int64",
        "UInt64",
        "Int128",
        "UInt128",
        "Float",
        "Double",
    ].map { "Swift.\($0)" })

    private static func isStandardValueType(_ type: String) -> Bool {
        scalarTypes.contains(type) || ["Swift.Array<", "Swift.Set<", "Swift.Dictionary<"].contains {
            type.hasPrefix($0)
        }
    }

    static func symbol(_ token: TokenSyntax, in path: URL, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).flatMap { $0["key.usr"] as? String }
    }

    private struct Candidate {
        let call: FunctionCallExprSyntax
        let base: ExprSyntax
        let name: TokenSyntax
        let seed: LabeledExprSyntax
        let closure: ClosureExprSyntax

        init?(_ call: FunctionCallExprSyntax) {
            guard !call.hasError, call.additionalTrailingClosures.isEmpty, let first = call.arguments.first,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "reduce",
                  let base = member.base else { return nil }
            if let trailing = call.trailingClosure, call.arguments.count == 1 {
                closure = trailing
            } else if call.trailingClosure == nil, call.arguments.count == 2, let last = call.arguments.last,
                      last.label == nil, let enclosed = last.expression.as(ClosureExprSyntax.self) {
                closure = enclosed
            } else {
                return nil
            }
            guard closure.signature?.capture == nil, closure.signature?.attributes.isEmpty != false else { return nil }
            self.call = call
            self.base = base
            name = member.declName.baseName
            seed = first
        }

        func resultIsUsed(reads: [String: [TokenSyntax]], path: URL, arguments: [String]) -> Bool {
            if call.parent?.is(ReturnStmtSyntax.self) == true {
                return true
            }
            if let argument = call.parent?.as(LabeledExprSyntax.self),
               argument.parent?.parent?.is(FunctionCallExprSyntax.self) == true {
                return true
            }
            guard let binding = call.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let uses = reads[name.text], let original = symbol(name, in: path, arguments: arguments)
            else { return false }
            return uses.contains {
                $0.position >= call.endPosition && symbol($0, in: path, arguments: arguments) == original
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()
        var reads = [String: [TokenSyntax]]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            reads[node.baseName.text, default: []].append(node.baseName)
        }
    }
}
