import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ConcatenatedTarReaderRule: AnalyzerRule {
    var configuration = ConcatenatedTarReaderConfiguration()

    static let description = RuleDescription(
        identifier: "concatenated_tar_reader",
        name: "Concatenated TAR Reader",
        description: "Review explicit requests for a TAR reader to continue past the end of an archive",
        rationale: """
            Libarchive normally stops reading TAR entries at the archive boundary. The analyzer checks
            explicit read options following registration of the TAR format on the same reader. Set
            `archive_modules` to the Clang modules through which the target imports libarchive.

            A service that intentionally imports concatenated archives can configure `bounded_readers`
            with its qualified function name and `maximum_bytes`. The exception requires a directly
            following return from `archive_read_open_memory` on the same reader with a bounded byte count.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !configuration.archiveModules.isEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let symbols = LibarchiveSymbols(path: path, arguments: compilerArguments, modules: configuration.archiveModules)
        let resolver = Resolver(symbols: symbols, constants: visitor.constants)
        return visitor.sequences.compactMap { sequence -> StyleViolation? in
            guard let setting = resolver.activatedOption(sequence),
                  !resolver.isBounded(sequence, policies: configuration.boundedReaders) else { return nil }
            let location = Location(file: file, position: setting.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private struct Setup {
        let support: FunctionCallExprSyntax
        let setter: FunctionCallExprSyntax
        let next: CodeBlockItemSyntax?
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var sequences = [Setup]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            let items = Array(node)
            for index in items.indices.dropFirst() {
                guard let setter = LibarchiveSymbols.directCall(items[index]),
                      let name = setter.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                        setter.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      ["archive_read_set_option", "archive_read_set_format_option", "archive_read_set_options"]
                        .contains(name.text),
                      let support = LibarchiveSymbols.directCall(items[index - 1]) else { continue }
                sequences.append(Setup(support: support, setter: setter, next: items.dropFirst(index + 1).first))
            }
        }
    }

    private struct Resolver {
        let symbols: LibarchiveSymbols
        let constants: FileLocalConstants
        private let option = "read_concatenated_archives"

        func activatedOption(_ setup: Setup) -> ExprSyntax? {
            guard let reader = symbols.reference(setup.setter.arguments.first?.expression),
                  symbols.reference(setup.support.arguments.first?.expression) == reader,
                  let format = symbols.function(setup.support),
                  ["archive_read_support_format_tar", "archive_read_support_format_all"].contains(format),
                  let setter = symbols.function(setup.setter) else { return nil }
            let args = Array(setup.setter.arguments.map(\.expression))
            let tarOnly = format == "archive_read_support_format_tar"
            if setter == "archive_read_set_options", args.count == 2, let options = string(args[1]),
               enables(options: options, tarOnly: tarOnly) {
                return args[1]
            }
            guard ["archive_read_set_format_option", "archive_read_set_option"].contains(setter), args.count == 4,
                  string(args[1]) == "tar" || (tarOnly && args[1].is(NilLiteralExprSyntax.self)),
                  string(args[2]) == option, let value = string(args[3]), !value.isEmpty else { return nil }
            return args[2]
        }

        private func enables(options: String, tarOnly: Bool) -> Bool {
            var enabled = false
            for optionText in options.split(separator: ",") {
                var field = optionText
                if field.hasPrefix("tar:") {
                    field = field.dropFirst(4)
                } else if !tarOnly {
                    return false
                }
                let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if pair.first == Substring(option) {
                    enabled = pair.count == 1 || !pair[1].isEmpty
                } else if field == "!" + option {
                    enabled = false
                } else {
                    return false
                }
            }
            return enabled
        }

        private func string(_ expression: ExprSyntax) -> String? {
            var visited = Set<Int>()
            let value = constants.value(of: expression, in: symbols.path,
                                        arguments: symbols.arguments, visited: &visited)
            let literal = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            return literal.map { String($0.prefix { $0 != "\0" }) }
        }

        func isBounded(_ setup: Setup, policies: [BoundedTarReader]) -> Bool {
            guard !policies.isEmpty, let next = setup.next?.item.as(ReturnStmtSyntax.self)?.expression,
                  let open = next.as(FunctionCallExprSyntax.self), symbols.function(open) == "archive_read_open_memory",
                  let reader = symbols.reference(open.arguments.first?.expression),
                  reader == symbols.reference(setup.setter.arguments.first?.expression), open.arguments.count == 3,
                  let size = open.arguments.last?.expression, let limit = byteLimit(size),
                  let owner = enclosingFunction(setup.setter) else { return false }
            return policies.contains { $0.function == owner && limit <= $0.maximumBytes }
        }

        private func byteLimit(_ expression: ExprSyntax) -> Int? {
            func positive(_ value: ExprSyntax) -> Int? {
                guard let text = value.as(IntegerLiteralExprSyntax.self)?.literal.text,
                      let size = Int(text.replacingOccurrences(of: "_", with: "")), size > 0 else { return nil }
                return size
            }
            if let limit = positive(expression) {
                return limit
            }
            guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.count == 2,
                  let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  let method = symbols.cursor(name), method.moduleName == "Swift", method.name == "min(_:_:)",
                  let count = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
                  let member = ResolvedSymbolPath(at: count.declName.baseName, in: symbols.path,
                                                  compilerArguments: symbols.arguments)?.components,
                  member == ["Swift", "UnsafeRawBufferPointer", "count"],
                  let bound = call.arguments.last?.expression else { return nil }
            return positive(bound)
        }

        private func enclosingFunction(_ call: FunctionCallExprSyntax) -> String? {
            var ancestor = Syntax(call).parent
            while let node = ancestor {
                if let function = node.as(FunctionDeclSyntax.self) {
                    let owner = ResolvedSymbolPath(at: function.name, in: symbols.path,
                                                   compilerArguments: symbols.arguments)
                    return owner?.components.joined(separator: ".")
                }
                ancestor = node.parent
            }
            return nil
        }
    }
}
