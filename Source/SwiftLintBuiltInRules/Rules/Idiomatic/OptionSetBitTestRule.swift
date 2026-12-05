import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct OptionSetBitTestRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "option_set_bit_test",
        name: "Option Set Bit Test",
        description: "Use the OptionSet operation that matches this raw bit comparison",
        rationale: """
            Comparing a masked raw value to zero tests for any common bit. Comparing it to the complete mask tests
            for every bit. These operations differ for composite and empty masks. The analyzer resolves raw storage
            and tests the proposed set operation against the original compiler inputs. It recognizes plain local
            option sets and common Foundation sets for comparing strings and enumerating directories. For data
            writing options it recognizes the independent atomic and overwrite flags, excluding file protection modes.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: OptionSetBitTestRuleExamples.nonTriggeringExamples,
        triggeringExamples: OptionSetBitTestRuleExamples.triggeringExamples,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.sites.compactMap { site in
            guard let proposal = site.proposal(
                types: types, storage: visitor.fields, allowLocal: !visitor.hasExtensions, path: path,
                arguments: compilerArguments
            ),
                  site.verifies(proposal, source: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Express this bit test as '\(proposal.text)'"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: site.position), reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var fields = [Int: LocalOptions]()
        var hasExtensions = false

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let site = Site(node) { sites.append(site) }
        }

        override func visitPost(_ node: StructDeclSyntax) {
            if let options = LocalOptions(node) { fields[options.rawOffset] = options }
        }

        override func visitPost(_: ExtensionDeclSyntax) { hasExtensions = true }
    }
}

private struct LocalOptions {
    let conformance: TokenSyntax
    let rawOffset: Int
    let fileScoped: Bool
    let masks: [Int: ConstantMask]

    init?(_ node: StructDeclSyntax) {
        guard node.attributes.isEmpty, node.genericParameterClause == nil,
              let inherited = node.inheritanceClause?.inheritedTypes.onlyElement?.type,
              let name = inherited.as(IdentifierTypeSyntax.self)?.name ?? inherited.as(MemberTypeSyntax.self)?.name,
              name.text == "OptionSet", node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
        else { return nil }
        var raw: TokenSyntax?
        var masks = [Int: ConstantMask]()
        for member in node.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.bindingSpecifier.tokenKind == .keyword(.let), let binding = variable.bindings.onlyElement,
                  binding.accessorBlock == nil else { return nil }
            if variable.modifiers.contains(keyword: .static) {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                   let constant = ConstantMask(binding.initializer?.value) {
                    masks[name.positionAfterSkippingLeadingTrivia.utf8Offset] = constant
                }
                continue
            }
            guard raw == nil, let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  identifier.text == "rawValue", binding.initializer == nil,
                  variable.modifiers.allSatisfy({ ["private", "fileprivate", "internal", "package", "public"]
                          .contains($0.name.text) }) else { return nil }
            raw = identifier
        }
        guard let raw else { return nil }
        self.masks = masks
        conformance = name
        rawOffset = raw.positionAfterSkippingLeadingTrivia.utf8Offset
        fileScoped = node.modifiers.contains(keyword: .private) || node.modifiers.contains(keyword: .fileprivate)
    }
}

private enum MaskWidth { case single, multiple }

private struct ConstantMask {
    let literal: Int
    let shift: TokenSyntax?

    init?(_ value: ExprSyntax?) {
        guard let call = value?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Self",
              let argument = call.arguments.onlyElement, argument.label?.text == "rawValue" else { return nil }
        if let integer = argument.expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, integer > 0 {
            literal = integer
            shift = nil
        } else if let expression = argument.expression.as(InfixOperatorExprSyntax.self),
                  expression.leftOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 1,
                  let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "<<",
                  let count = expression.rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
            literal = count
            shift = token
        } else {
            return nil
        }
    }

    func bits(integer: String, path: URL, arguments: [String]) -> MaskWidth? {
        guard let shift else { return literal.nonzeroBitCount == 1 ? .single : .multiple }
        // The narrowest targets supported by Swift have 32-bit Int and UInt.
        let width = Int(integer.filter(\.isNumber)) ?? 32
        guard literal < width, shift.refersToStandardLibrarySymbol(
            named: "<<(_:_:)", in: path, compilerArguments: arguments
        ) else { return nil }
        return .single
    }
}

private struct RawAccess {
    let expression: ExprSyntax
    let value: ExprSyntax
    let raw: TokenSyntax

    init?(_ node: ExprSyntax) {
        guard let member = node.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "rawValue",
              let base = member.base else { return nil }
        expression = node
        value = base
        raw = member.declName.baseName
    }
}

private struct Site {
    let node: InfixOperatorExprSyntax
    let receiver: RawAccess
    let mask: RawAccess
    let compare: TokenSyntax
    let bitAnd: TokenSyntax
    let all: Bool

    var position: AbsolutePosition { compare.positionAfterSkippingLeadingTrivia }

    init?(_ node: InfixOperatorExprSyntax) {
        guard let comparison = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["==", "!="].contains(comparison.text) else { return nil }
        let target: ExprSyntax
        let bits: InfixOperatorExprSyntax
        if let operation = node.leftOperand.unwrappedIntersection {
            bits = operation
            target = node.rightOperand
        } else if let operation = node.rightOperand.unwrappedIntersection {
            bits = operation
            target = node.leftOperand
        } else {
            return nil
        }
        guard let operation = bits.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              let left = RawAccess(bits.leftOperand), let right = RawAccess(bits.rightOperand) else { return nil }
        if let matched = RawAccess(target) {
            if right.value.trimmedDescription == matched.value.trimmedDescription {
                receiver = left
                mask = right
            } else if left.value.trimmedDescription == matched.value.trimmedDescription {
                receiver = right
                mask = left
            } else {
                return nil
            }
            all = true
        } else if target.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 0 {
            if left.value.isStableLocal {
                receiver = left
                mask = right
            } else {
                receiver = right
                mask = left
            }
            all = false
        } else {
            return nil
        }
        guard receiver.value.isStableLocal, receiver.value.trimmedDescription != mask.value.trimmedDescription
        else { return nil }
        self.node = node
        compare = comparison
        bitAnd = operation
    }

    func proposal(
        types: SourceKitExpressionTypes, storage: [Int: LocalOptions], allowLocal: Bool, path: URL, arguments: [String]
    ) -> Proposal? {
        guard let type = types[receiver.value], types[mask.value] == type,
              let integer = types[receiver.expression], types[mask.expression] == integer,
              Self.integerTypes.contains(integer),
              bitAnd.refersToStandardLibrarySymbol(named: "&(_:_:)", in: path, compilerArguments: arguments),
              compare.refersToStandardLibrarySymbol(
                  named: compare.text + "(_:_:)", in: path, compilerArguments: arguments
              )
        else { return nil }
        let single: Bool
        if let names = Self.foundationOptions[type] {
            guard receiver.raw.refersToSystemSymbol(named: "rawValue", inModules: ["Foundation"], in: path,
                                                    compilerArguments: arguments) else { return nil }
            if mask.value.isStableLocal {
                // Writing options encode the file protection mode as an enumeration within the mask.
                guard type != "Foundation.NSData.WritingOptions" else { return nil }
                single = false
            } else {
                guard let member = mask.value.as(MemberAccessExprSyntax.self), let qualifier = member.base,
                      qualifier.isTypeReference(path: path, arguments: arguments),
                      names.contains(member.declName.baseName.text),
                      member.declName.baseName.isFoundationOption(in: path, arguments: arguments) else { return nil }
                single = true
            }
        } else {
            guard allowLocal,
                  let field = receiver.raw.localField(in: path, arguments: arguments), let options = storage[field],
                  options.fileScoped || arguments.indicateSingleSource(path),
                  options.conformance.refersToStandardLibrarySymbol(
                      named: "OptionSet", in: path, compilerArguments: arguments
                  ) else { return nil }
            if mask.value.isStableLocal {
                single = false
            } else {
                guard let member = mask.value.as(MemberAccessExprSyntax.self), let qualifier = member.base,
                      qualifier.isTypeReference(path: path, arguments: arguments),
                      let declaration = member.declName.baseName.localField(
                          in: path, arguments: arguments, static: true
                      ),
                      let constant = options.masks[declaration],
                      let result = constant.bits(integer: integer, path: path, arguments: arguments)
                else { return nil }
                single = result == .single
            }
        }
        let negated = single && !all ? compare.text == "==" : compare.text == "!="
        return Proposal(
            receiver: receiver.value.trimmedDescription, mask: mask.value.trimmedDescription,
            contains: single || all, negated: negated, writingOption: type == "Foundation.NSData.WritingOptions"
        )
    }

    func verifies(_ proposal: Proposal, source: String, path: URL, arguments: [String]) -> Bool {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        let bytes = source.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex) else { return false }
        var contents = source
        contents.replaceSubrange(lower..<upper, with: proposal.text)
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            proposal.symbols.allSatisfy { offset, symbol in
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: virtual.filepath, offset: ByteCount(start + offset), arguments: inputs
                )
                guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
                      info["key.name"]?.isEqualTo(symbol) == true,
                      let module = info["key.modulename"] as? String else { return false }
                let foundationContains = proposal.writingOption && symbol == "contains(_:)" && module == "Foundation"
                return module == "Swift" || foundationContains
            }
        }
    }

    private static let integerTypes: Set<String> = [
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
    ]

    private static let foundationOptions: [String: Set<String>] = [
        "Foundation.NSString.CompareOptions": [
            "caseInsensitive",
            "literal",
            "backwards",
            "anchored",
            "numeric",
            "diacriticInsensitive",
            "widthInsensitive",
        ],
        "Foundation.NSData.WritingOptions": ["atomic", "withoutOverwriting"],
        "Foundation.FileManager.DirectoryEnumerationOptions": [
            "skipsSubdirectoryDescendants",
            "skipsPackageDescendants",
            "skipsHiddenFiles",
        ],
    ]
}

private struct Proposal {
    let text: String
    let symbols: [(Int, String)]
    let writingOption: Bool

    init(receiver: String, mask: String, contains: Bool, negated: Bool, writingOption: Bool) {
        self.writingOption = writingOption
        var text = negated ? "!" : ""
        var symbols = negated ? [(0, "!(_:)")] : []
        text += receiver + "."
        symbols.append((text.utf8.count, contains ? "contains(_:)" : "intersection(_:)"))
        text += (contains ? "contains(" : "intersection(") + mask + ")"
        if !contains {
            text += "."
            symbols.append((text.utf8.count, "isEmpty"))
            text += "isEmpty"
        }
        self.text = text
        self.symbols = symbols
    }
}

private extension ExprSyntax {
    var unwrappedIntersection: InfixOperatorExprSyntax? {
        let inner = `as`(TupleExprSyntax.self)?.elements.onlyElement.map(\.expression) ?? self
        guard let operation = inner.as(InfixOperatorExprSyntax.self),
              operation.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "&" else { return nil }
        return operation
    }

    var isStableLocal: Bool {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return false }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let found = names.first?.syntax else { return false }
                if let parameter = found.as(FunctionParameterSyntax.self) {
                    return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
                }
                guard let binding = found.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                      binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
                      let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent else { return false }
                return scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self)
            case .lookForImplicitClosureParameters: continue
            default: return false
            }
        }
        return false
    }

    func isTypeReference(path: URL, arguments: [String]) -> Bool {
        let tokens = tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .period }
        guard tokens.isNotEmpty else { return false }
        return tokens.allSatisfy { token in
            guard let kind = token.cursor(in: path, arguments: arguments)?["key.kind"] as? String else { return false }
            return ["module", "struct", "class", "enum", "typealias"].contains { kind == "source.lang.swift.ref." + $0 }
        }
    }
}

private extension TokenSyntax {
    func cursor(in path: URL, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        return try? Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
            .sendIfNotDisabled()
    }

    func localField(in path: URL, arguments: [String], static isStatic: Bool = false) -> Int? {
        let kind = isStatic ? "source.lang.swift.ref.var.static" : "source.lang.swift.ref.var.instance"
        guard let info = cursor(in: path, arguments: arguments), info["key.kind"]?.isEqualTo(kind) == true,
              let source = info["key.filepath"] as? String, let field = info["key.offset"] as? Int64,
              source == path.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        else { return nil }
        return Int(field)
    }

    func isFoundationOption(in path: URL, arguments: [String]) -> Bool {
        guard let info = cursor(in: path, arguments: arguments), info["key.is_system"]?.isEqualTo(true) == true,
              let module = info["key.modulename"] as? String else { return false }
        return (module == "Foundation" || module.hasPrefix("Foundation.")) &&
            info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.static") == true
    }
}

private extension [String] {
    func indicateSingleSource(_ file: URL) -> Bool {
        !contains { $0.hasPrefix("@") || $0 == "-filelist" || $0.hasSuffix(".SwiftFileList") } &&
            filter { $0.hasSuffix(".swift") } == [file.filepath]
    }
}
