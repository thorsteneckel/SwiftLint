import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct CooperativeDescriptorWaitRule: AnalyzerRule {
    var configuration = CooperativeDescriptorWaitConfiguration()

    static let description = RuleDescription(
        identifier: "cooperative_descriptor_wait",
        name: "Cooperative Descriptor Wait",
        description: "Use event-driven descriptor readiness in a cooperative task, main actor, or SwiftNIO event loop",
        rationale: """
            POSIX poll and select can block the current thread until a descriptor becomes ready or a
            timeout expires. Use the networking framework's event callback or a DispatchSource for
            descriptor readiness. The rule checks a known nonzero poll timeout, an unbounded select,
            or a select with a freshly initialized, positive timeval. A zero timeout probes readiness.

            A dedicated I/O thread can implement its own polling loop. The analyzer follows the execution
            context of the call and recognizes SwiftNIO handler requirements and event-loop submissions.
            List wrappers using dedicated executors under `dedicated_executors` by resolved declaration path.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let dedicated = configuration.dedicatedExecutors
        let cooperative = CooperativeExecutionContext(path: path, arguments: compilerArguments,
                                                      dedicatedExecutors: dedicated)
        let eventLoop = NIOEventLoopContext(path: path, arguments: compilerArguments, dedicatedExecutors: dedicated)
        let context = Context(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.calls.compactMap { call in
            guard let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  cooperative.contains(ExprSyntax(call)) || eventLoop.contains(ExprSyntax(call)),
                  context.canWait(call, name: name) else { return nil }
            let location = Location(file: file, position: name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private struct Context {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func canWait(_ call: FunctionCallExprSyntax, name: TokenSyntax) -> Bool {
            guard let symbol = resolved(name), symbol.preciseIdentifier == "c:@F@" + name.text,
                  let module = symbol.components.first,
                  ["Darwin", "Glibc", "SwiftGlibc", "Musl", "SwiftMusl"].contains(module) ||
                  module.hasPrefix("_DarwinFoundation"), let timeout = call.arguments.last?.expression
            else { return false }
            if name.text == "poll" {
                guard call.arguments.count == 3, let value = integer(timeout) else { return false }
                return value != 0
            }
            guard call.arguments.count == 5 else { return false }
            if timeout.is(NilLiteralExprSyntax.self) {
                return true
            }
            guard let pointer = timeout.as(InOutExprSyntax.self)?.expression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let value = freshTimeval(pointer, call: call),
                  let seconds = value.arguments.first, seconds.label?.text == "tv_sec",
                  let micros = value.arguments.last, micros.label?.text == "tv_usec",
                  let sec = integer(seconds.expression), let usec = integer(micros.expression),
                  sec >= 0, (0..<1_000_000).contains(usec) else { return false }
            return sec > 0 || usec > 0
        }

        private func freshTimeval(_ pointer: TokenSyntax, call: FunctionCallExprSyntax) -> FunctionCallExprSyntax? {
            var node = call.parent
            while let current = node, !current.is(CodeBlockItemSyntax.self) {
                node = current.parent
            }
            guard let item = node?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self),
                  let index = list.index(of: item), index != list.startIndex,
                  item.tokens(viewMode: .sourceAccurate).count(where: { $0.text == pointer.text }) == 1,
                  let declaration = list[list.index(before: index)].item.as(VariableDeclSyntax.self),
                  declaration.bindingSpecifier.tokenKind == .keyword(.var), declaration.attributes.isEmpty,
                  let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  name.text == pointer.text, let value = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                  value.arguments.count == 2, let label = value.arguments.first?.label,
                  let constructor = resolved(label),
                  constructor.components.suffix(2) == ["timeval", "init(tv_sec:tv_usec:)"]
            else { return nil }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(pointer.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(),
                  path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  info["key.offset"] as? Int64 == Int64(name.positionAfterSkippingLeadingTrivia.utf8Offset)
            else { return nil }
            return value
        }

        private func integer(_ input: ExprSyntax) -> Int64? {
            var seen = Set<Int>()
            guard let value = constants.value(of: input, in: path, arguments: arguments, visited: &seen)
            else { return nil }
            var operand = value
            var sign: Int64 = 1
            if let prefix = value.as(PrefixOperatorExprSyntax.self) {
                guard ["+", "-"].contains(prefix.operator.text),
                      isStandardSign(prefix) else { return nil }
                operand = prefix.expression
                sign = prefix.operator.text == "-" ? -1 : 1
            }
            guard let literal = operand.as(IntegerLiteralExprSyntax.self)?.literal.text else { return nil }
            let text = literal.replacingOccurrences(of: "_", with: "").lowercased()
            let (prefix, radix) = [("0x", 16), ("0o", 8), ("0b", 2)].first { text.hasPrefix($0.0) } ?? ("", 10)
            return Int64(text.dropFirst(prefix.count), radix: radix).map { sign * $0 }
        }

        private func isStandardSign(_ prefix: PrefixOperatorExprSyntax) -> Bool {
            if resolved(prefix.operator)?.components.first == "Swift" {
                return true
            }
            guard prefix.operator.text == "-", prefix.expression.is(IntegerLiteralExprSyntax.self) else { return false }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(prefix.operator.positionAfterSkippingLeadingTrivia),
                arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), let usr = info["key.usr"] as? String
            else { return false }
            // The compiler folds a directly negated integer literal and resolves the minus to its integer type.
            return ["s:Si", "s:s5Int32V", "s:s5Int64V"].contains(usr)
        }

        private func resolved(_ name: TokenSyntax) -> ResolvedSymbolPath? {
            ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments, requiringSystem: true)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let name = node.calledExpression.lastToken(viewMode: .sourceAccurate),
               ["select", "poll"].contains(name.text) {
                calls.append(node)
            }
        }
    }
}
