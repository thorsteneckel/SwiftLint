import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ShippingDebugTrapRule: AnalyzerRule {
    var configuration = ShippingDebugTrapConfiguration()

    static let description = RuleDescription(
        identifier: "shipping_debug_trap",
        name: "Shipping Debug Trap",
        description: "Review explicit breakpoint signals compiled into a shipping target",
        rationale: """
            Configure the product modules under `shipping_modules` and analyze the compiler log from that
            build. By default the rule selects optimized builds without DEBUG. For a project with an explicit
            shipping condition, set `shipping_conditions` to its Swift compilation flags, such as PRODUCTION.
            Only calls present in the compiler's active index are checked.

            A call to raise(SIGTRAP) or kill(getpid(), SIGTRAP) intentionally interrupts the current process.
            The diagnostic identifies the active module, build settings and system function for review.
            Keep crash-test executables and debugging tools outside the configured product modules.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.shippingModules.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let build = configuration.shippingBuild(compilerArguments) else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.calls.isEmpty,
              let index = try? Request.index(file: path.filepath, arguments: compilerArguments).sendIfNotDisabled()
        else { return [] }
        let positions = SourceKittenDictionary(index).traverseEntitiesDepthFirst { _, entity -> AbsolutePosition? in
            guard let usr = entity.symbolIdentifier, ["c:@F@raise", "c:@F@kill"].contains(usr),
                  let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        }
        let active = Set(positions)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.calls.compactMap { call in
            let position = call.name.positionAfterSkippingLeadingTrivia
            guard active.contains(position),
                  let module = resolver.module(for: call.name, usr: "c:@F@" + call.name.text),
                  resolver.isTrap(call.signal), call.target.map(resolver.isCurrentProcess) ?? true else { return nil }
            let ancestors = sequence(first: Syntax(call.name), next: \.parent)
            let condition = ancestors.lazy.compactMap { $0.as(IfConfigClauseSyntax.self) }.first
            let clause = condition.map { branch in
                " in " + branch.poundKeyword.text + (branch.condition.map { " " + $0.trimmedDescription } ?? "")
            }
            let reason = "Review \(module).\(call.name.text) sending SIGTRAP in \(build)\(clause ?? "")"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }
}

private extension ShippingDebugTrapRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [(name: TokenSyntax, signal: ExprSyntax, target: ExprSyntax?)]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let first = node.arguments.first, let last = node.arguments.last else { return }
            if name.text == "raise", node.arguments.count == 1 {
                calls.append((name, first.expression, nil))
            } else if name.text == "kill", node.arguments.count == 2 {
                calls.append((name, last.expression, first.expression))
            }
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func isTrap(_ expression: ExprSyntax) -> Bool {
            var current = expression
            var visited = Set<Int>()
            while let name = current.as(DeclReferenceExprSyntax.self)?.baseName ??
                current.as(MemberAccessExprSyntax.self)?.declName.baseName {
                if name.text == "SIGTRAP", module(for: name, usr: "c:@macro@SIGTRAP") != nil {
                    return true
                }
                guard let identifier = current.as(DeclReferenceExprSyntax.self)?.baseName,
                      let binding = constants.initializer(for: identifier, in: path, arguments: arguments),
                      visited.insert(binding.offset).inserted else { return false }
                current = binding.expression
            }
            return false
        }

        func isCurrentProcess(_ expression: ExprSyntax) -> Bool {
            var visited = Set<Int>()
            let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
            guard let call = value?.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate), name.text == "getpid"
            else { return false }
            return module(for: name, usr: "c:@F@getpid") != nil
        }

        func module(for token: TokenSyntax, usr: String) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
                  info["key.usr"] as? String == usr else { return nil }
            return info["key.modulename"] as? String
        }
    }
}
