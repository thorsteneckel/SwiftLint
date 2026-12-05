import Foundation
import SwiftLintCore
import SwiftSyntax

struct TarExtractionSafeguardsRule: AnalyzerRule {
    var configuration = TarExtractionSafeguardsConfiguration()

    static let description = RuleDescription(
        identifier: "tar_extraction_safeguards",
        name: "TAR Extraction Safeguards",
        description: "Enable libarchive's path protection flags when extracting untrusted TAR input",
        rationale: """
            Configure `untrusted_tar_functions` with qualified functions that extract external TAR input.
            The rule resolves libarchive through `archive_modules` and checks the extraction flags for
            absolute pathnames, parent-directory components, and symbolic links. For a disk writer
            passed to `archive_read_extract2` it examines a directly preceding options call or fresh
            writer allocation. A missing flag is reported at the extraction site.

            These flags govern libarchive's own disk writer. Separate destination and concurrency
            policies may still apply to the surrounding application.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let functions = configuration.untrustedTarFunctions
        guard !functions.isEmpty, !configuration.archiveModules.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let symbols = LibarchiveSymbols(path: path, arguments: compilerArguments, modules: configuration.archiveModules)
        let resolver = Resolver(symbols: symbols, constants: visitor.constants)
        return visitor.uses.compactMap { use -> StyleViolation? in
            guard let owner = ResolvedSymbolPath(at: use.owner, in: path, compilerArguments: compilerArguments),
                  functions.contains(owner.components.joined(separator: ".")),
                  let mask = resolver.flags(for: use) else { return nil }
            let missing = Resolver.protections.filter { mask & $0.bit == 0 }.map(\.name)
            guard !missing.isEmpty, let argument = use.call.arguments.last?.expression else { return nil }
            let reason = "Enable " + missing.joined(separator: ", ") + " for this untrusted TAR extraction"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: argument.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }

    private struct Use {
        let call: FunctionCallExprSyntax
        let owner: TokenSyntax
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var uses = [Use]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.arguments.count == 3,
                  let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  ["archive_read_extract", "archive_read_extract2"].contains(name.text) else { return }
            var ancestor = Syntax(node).parent
            while let parent = ancestor {
                if let function = parent.as(FunctionDeclSyntax.self) {
                    uses.append(Use(call: node, owner: function.name))
                    return
                }
                ancestor = parent.parent
            }
        }
    }

    private struct Resolver {
        let symbols: LibarchiveSymbols
        let constants: FileLocalConstants

        static let protections: [(name: String, bit: UInt32)] = [
            ("ARCHIVE_EXTRACT_SECURE_NOABSOLUTEPATHS", 0x10000),
            ("ARCHIVE_EXTRACT_SECURE_NODOTDOT", 0x0200),
            ("ARCHIVE_EXTRACT_SECURE_SYMLINKS", 0x0100),
        ]
        private static let ordinary: Set<String> = [
            "OWNER",
            "PERM",
            "TIME",
            "NO_OVERWRITE",
            "UNLINK",
            "ACL",
            "FFLAGS",
            "XATTR",
            "NO_AUTODIR",
            "NO_OVERWRITE_NEWER",
            "SPARSE",
            "MAC_METADATA",
            "NO_HFS_COMPRESSION",
            "HFS_COMPRESSION_FORCED",
            "CLEAR_NOCHANGE_FFLAGS",
            "SAFE_WRITES",
        ]

        func flags(for use: Use) -> UInt32? {
            guard let argument = use.call.arguments.last?.expression else { return nil }
            switch symbols.function(use.call) {
            case "archive_read_extract":
                return mask(argument)
            case "archive_read_extract2":
                guard let writer = symbols.reference(argument),
                      use.call.arguments.dropLast().allSatisfy({ $0.expression.is(DeclReferenceExprSyntax.self) }),
                      let prior = previousStatement(use.call) else { return nil }
                if let set = LibarchiveSymbols.directCall(prior),
                   symbols.function(set) == "archive_write_disk_set_options",
                   symbols.reference(set.arguments.first?.expression) == writer,
                   let flags = set.arguments.last?.expression {
                    return mask(flags)
                }
                guard let declaration = prior.item.as(VariableDeclSyntax.self),
                      declaration.bindingSpecifier.tokenKind == .keyword(.let),
                      let binding = declaration.bindings.onlyElement,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      symbols.cursor(name)?.symbolIdentifier == writer,
                      let open = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                      symbols.function(open) == "archive_write_disk_new" else { return nil }
                return 0
            default:
                return nil
            }
        }

        private func previousStatement(_ call: FunctionCallExprSyntax) -> CodeBlockItemSyntax? {
            var ancestor = Syntax(call).parent
            while let node = ancestor, !node.is(CodeBlockItemSyntax.self) {
                ancestor = node.parent
            }
            guard let item = ancestor?.as(CodeBlockItemSyntax.self), LibarchiveSymbols.directCall(item)?.id == call.id,
                  let list = item.parent?.as(CodeBlockItemListSyntax.self), let index = list.index(of: item),
                  index != list.startIndex else { return nil }
            return list[list.index(before: index)]
        }

        private func mask(_ expression: ExprSyntax, visited: Set<Int> = [], depth: Int = 0) -> UInt32? {
            guard depth < 48 else { return nil }
            if let literal = expression.as(IntegerLiteralExprSyntax.self) {
                let text = literal.literal.text.replacingOccurrences(of: "_", with: "")
                let (prefix, radix) = [("0x", 16), ("0b", 2), ("0o", 8)].first { text.hasPrefix($0.0) } ?? ("", 10)
                return UInt32(text.dropFirst(prefix.count), radix: radix)
            }
            if let group = expression.as(TupleExprSyntax.self), let item = group.elements.onlyElement,
               item.label == nil, item.trailingComma == nil {
                return mask(item.expression, visited: visited, depth: depth + 1)
            }
            if let infix = expression.as(InfixOperatorExprSyntax.self),
               let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
               let operation = symbols.cursor(token), operation.moduleName == "Swift", operation.name == "|(_:_:)",
               let lhs = mask(infix.leftOperand, visited: visited, depth: depth + 1),
               let rhs = mask(infix.rightOperand, visited: visited, depth: depth + 1) {
                return lhs | rhs
            }
            guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    expression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
            if let constant = constants.initializer(for: name, in: symbols.path, arguments: symbols.arguments),
               !visited.contains(constant.offset) {
                return mask(constant.expression, visited: visited.union([constant.offset]), depth: depth + 1)
            }
            guard let macro = symbols.cursor(name), let module = macro.moduleName, symbols.modules.contains(module),
                  name.text.hasPrefix("ARCHIVE_EXTRACT_"),
                  macro.symbolIdentifier?.hasSuffix("@macro@" + name.text) == true
            else { return nil }
            if let flag = Self.protections.first(where: { $0.name == name.text }) {
                return flag.bit
            }
            return Self.ordinary.contains(String(name.text.dropFirst("ARCHIVE_EXTRACT_".count))) ? 0 : nil
        }
    }
}
