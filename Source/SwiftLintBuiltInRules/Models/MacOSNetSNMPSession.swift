import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A verified opening call and the last settings written to its freshly initialized local session.
struct MacOSNetSNMPSession {
    let opening: AbsolutePosition
    let version: String?
    let securityLevel: String?

    static func openings(
        in file: SwiftLintFile, arguments: [String], modules: Set<String>, ruleID: String
    ) -> [Self] {
        guard modules.isNotEmpty, let path = file.path else { return [] }
        guard arguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: ruleID).print()
            return []
        }
        guard AppleCompilerTarget.matches(arguments),
              let module = argument("-module-name", in: arguments), modules.contains(module),
              let sdk = argument("-sdk", in: arguments), let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.blocks.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: arguments)
        else { return [] }
        let headers = URL(fileURLWithPath: sdk).appendingPathComponent("usr/include/net-snmp", isDirectory: true)
        let symbols = Symbols(file: file, path: path, arguments: arguments, headers: headers.resolvingSymlinksInPath())
        return visitor.blocks.flatMap(symbols.follow)
    }

    private static func argument(_ key: String, in arguments: [String]) -> String? {
        arguments.lastIndex(of: key).flatMap { arguments.dropFirst($0 + 1).first }
    }

    private final class Visitor: SyntaxVisitor {
        var blocks = [[NetSNMPSessionOperation]]()

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard node.parent?.is(CodeBlockSyntax.self) == true || node.parent?.is(ClosureExprSyntax.self) == true
            else { return }
            let operations = node.map(NetSNMPSessionOperation.init)
            if operations.contains(where: \.opensSession) {
                blocks.append(operations)
            }
        }
    }

    private struct State {
        let binding: String
        var initialized = false
        var version: String?
        var securityLevel: String?
    }
}

private extension MacOSNetSNMPSession {
    struct Symbols {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]
        let headers: URL

        func follow(_ operations: [NetSNMPSessionOperation]) -> [MacOSNetSNMPSession] {
            var state: State?
            return operations.compactMap { operation in
                switch operation {
                case let .variable(binding, constructor):
                    state = fresh(binding, constructor: constructor)
                case let .call(function, base):
                    return apply(function, base: base, state: &state)
                case let .field(base, property, value):
                    guard let current = state, current.initialized, matches(base, current)
                    else {
                        state = nil
                        return nil
                    }
                    state = writing(property, value: value, to: current)
                case .other:
                    state = nil
                }
                return nil
            }
        }

        private func apply(_ function: TokenSyntax, base: TokenSyntax, state: inout State?) -> MacOSNetSNMPSession? {
            let previous = state
            state = nil
            guard let previous, matches(base, previous),
                  isHeaderSymbol(function, usr: "c:@F@" + function.text, file: "session_api.h") else { return nil }
            if function.text == "snmp_sess_init" {
                state = State(binding: previous.binding, initialized: true)
                return nil
            }
            guard previous.initialized else { return nil }
            return MacOSNetSNMPSession(opening: function.positionAfterSkippingLeadingTrivia,
                                       version: previous.version, securityLevel: previous.securityLevel)
        }

        private func fresh(_ name: TokenSyntax, constructor: TokenSyntax) -> State? {
            let usr = constructor.text == "netsnmp_session" ? "c:@T@netsnmp_session" : "c:@S@snmp_session"
            let zeroInit = "s:So12snmp_sessionVABycfc"
            guard isHeaderSymbol(constructor, usr: usr, file: "types.h"),
                  symbol(constructor)?.secondarySymbols.contains(where: { $0.symbolIdentifier == zeroInit }) == true,
                  let local = symbol(name), local.kind == "source.lang.swift.decl.var.local",
                  let binding = local.symbolIdentifier
            else { return nil }
            return State(binding: binding)
        }

        private func matches(_ name: TokenSyntax, _ state: State) -> Bool {
            let local = symbol(name)
            return local?.kind == "source.lang.swift.ref.var.local" && local?.symbolIdentifier == state.binding
        }

        private func writing(_ field: TokenSyntax, value: ExprSyntax, to state: State) -> State? {
            guard isHeaderSymbol(field, usr: "c:@S@snmp_session@FI@" + field.text, file: "types.h") else { return nil }
            var updated = state
            switch field.text {
            case "version":
                guard let name = macro(value), name.hasPrefix("SNMP_VERSION_") else { return nil }
                updated.version = name
            case "securityLevel":
                guard let name = macro(value), name.hasPrefix("SNMP_SEC_LEVEL_") else { return nil }
                updated.securityLevel = name
            default:
                // A plain local reference or nil cannot pass an alias of the session to another call.
                let reference = value.as(DeclReferenceExprSyntax.self)?.baseName
                let local = reference?.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
                guard value.is(NilLiteralExprSyntax.self) || local == true else { return nil }
            }
            return updated
        }

        private func macro(_ value: ExprSyntax) -> String? {
            var expression = value
            if let call = value.as(FunctionCallExprSyntax.self) {
                let conversion = "s:SZss17FixedWidthIntegerRzrlEyxqd__cSzRd__lufc"
                guard let name = NetSNMPSessionOperation.reference(call.calledExpression), let target = symbol(name),
                      target.symbolIdentifier == "s:Si", target.moduleName == "Swift", call.trailingClosure == nil,
                      target.secondarySymbols.contains(where: { $0.symbolIdentifier == conversion }),
                      let argument = call.arguments.onlyElement, argument.label == nil else { return nil }
                expression = argument.expression
            }
            guard let name = NetSNMPSessionOperation.reference(expression),
                  isHeaderSymbol(name, usr: "c:@macro@" + name.text, file: "library/snmp.h") else { return nil }
            return name.text
        }

        private func isHeaderSymbol(_ token: TokenSyntax, usr: String, file: String) -> Bool {
            guard let info = symbol(token), info.symbolIdentifier == usr,
                  let location = info.value["key.filepath"] as? String
            else { return false }
            let source = URL(fileURLWithPath: location).resolvingSymlinksInPath()
            return source.path == headers.appendingPathComponent(file).path
        }

        private func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
    }
}
