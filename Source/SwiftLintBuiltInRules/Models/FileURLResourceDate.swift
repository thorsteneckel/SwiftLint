import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Work with the same Foundation date key and error mode through the typed URL resource API.
struct FileURLResourceDate {
    let names: Set<String>

    func positions(in file: SwiftLintFile, compilerArguments: [String]) -> [AbsolutePosition] {
        guard let path = file.path, AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree
        else { return [] }
        let finder = DateQueryVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        let candidates = finder.candidates.filter { names.contains($0.resourceName) }
        guard !candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return candidates.compactMap { candidate in
            guard candidate.resolves(file: symbols, constants: finder.constants, types: types),
                  candidate.verify(candidate.resourceName, bytes: bytes, file: symbols) else { return nil }
            return candidate.call.positionAfterSkippingLeadingTrivia
        }
    }
}

private struct ResourceDateQuery {
    let firstItem: CodeBlockItemSyntax
    let returned: AsExprSyntax
    let output: DeclReferenceExprSyntax
    let call: FunctionCallExprSyntax
    let method: TokenSyntax
    let receiver: ExprSyntax
    let url: ExprSyntax
    let copiedPath: TokenSyntax?
    let constructor: TokenSyntax?
    let key: TokenSyntax
    let optional: Bool

    var resourceName: String { String(key.text.dropLast(3)) }

    init?(_ node: ReturnStmtSyntax) {
        guard let cast = node.expression?.as(AsExprSyntax.self), cast.questionOrExclamationMark?.text == "?",
              let output = cast.expression.as(DeclReferenceExprSyntax.self),
              let item = node.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self)
        else { return nil }
        let prior = list.prefix(while: { $0.id != item.id }).suffix(2)
        guard prior.count == 2, let first = prior.first, let query = prior.last,
              let declaration = first.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, declaration.bindingSpecifier.tokenKind == .keyword(.var),
              let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
              binding.initializer?.value.is(NilLiteralExprSyntax.self) != false,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == output.baseName.text,
              list.tokens(viewMode: .sourceAccurate).filter({ $0.text == output.baseName.text }).count == 3,
              let operation = Self.operation(query), operation.questionOrExclamationMark?.text != "!",
              let call = operation.expression.as(FunctionCallExprSyntax.self), call.arguments.count == 2,
              call.trailingClosure == nil, let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "getResourceValue", let receiver = method.base,
              let firstArg = call.arguments.first, firstArg.label == nil,
              let pointer = firstArg.expression.as(InOutExprSyntax.self)?.expression.as(DeclReferenceExprSyntax.self),
              pointer.baseName.text == output.baseName.text,
              let field = call.arguments.last, field.label?.text == "forKey",
              let key = field.expression.as(MemberAccessExprSyntax.self), key.base == nil,
              key.declName.baseName.text.hasSuffix("Key") else { return nil }
        if let tuple = receiver.as(TupleExprSyntax.self), let child = tuple.elements.onlyElement,
           let bridge = child.expression.as(AsExprSyntax.self), bridge.questionOrExclamationMark == nil {
            url = bridge.expression
            copiedPath = nil
            constructor = nil
        } else {
            guard operation.questionOrExclamationMark?.text == "?", let copy = receiver.as(FunctionCallExprSyntax.self),
                  let token = copy.calledExpression.lastToken(viewMode: .sourceAccurate), token.text == "NSURL",
                  let arg = copy.arguments.onlyElement, arg.label?.text == "fileURLWithPath",
                  let field = arg.expression.as(MemberAccessExprSyntax.self), field.declName.baseName.text == "path",
                  let url = field.base else { return nil }
            self.url = url
            copiedPath = field.declName.baseName
            constructor = token
        }
        firstItem = first
        returned = cast
        self.output = output
        self.call = call
        self.method = method.declName.baseName
        self.receiver = receiver
        self.key = key.declName.baseName
        optional = operation.questionOrExclamationMark != nil
    }

    private static func operation(_ item: CodeBlockItemSyntax) -> TryExprSyntax? {
        if let direct = item.item.as(TryExprSyntax.self) {
            return direct
        }
        guard let assignment = item.item.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self),
              assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) else { return nil }
        return assignment.rightOperand.as(TryExprSyntax.self)
    }

    func resolves(file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes) -> Bool {
        let modules: Set<String> = ["Foundation.NSURL", "Foundation"]
        guard types[output] == "Swift.Optional<AnyObject>", types[returned] == "Swift.Optional<Foundation.Date>",
              types[receiver] == "Foundation.NSURL", types[url] == "Foundation.URL",
              method.refersToSystemSymbol(named: "getResourceValue(_:forKey:)", inModules: modules,
                                          in: file.path, compilerArguments: file.arguments),
              key.refersToSystemSymbol(named: key.text, inModules: modules,
                                       in: file.path, compilerArguments: file.arguments) else { return false }
        guard let copiedPath, let constructor else { return file.isLocalURL(url, constants: constants) }
        guard file.isFreshFileURL(url, before: firstItem, constants: constants),
              file.isFoundation(copiedPath, owner: .url, matching: { $0 == "path" }) else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.path.filepath, offset: ByteCount(constructor.positionAfterSkippingLeadingTrivia),
            arguments: file.arguments
        )
        guard let info = try? request.sendIfNotDisabled(), info["key.usr"] as? String == "c:objc(cs)NSURL",
              let inits = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] else { return false }
        return inits.contains {
            $0["key.is_system"]?.isEqualTo(true) == true &&
                $0["key.usr"] as? String == "c:objc(cs)NSURL(im)initFileURLWithPath:"
        }
    }

    func verify(_ name: String, bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        let start = firstItem.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = returned.endPositionBeforeTrailingTrivia.utf8Offset
        let preview = FileURLDatePreview(file: file, bytes: bytes)
        return preview.verify(name, from: url, suppressingErrors: optional, replacing: start..<end, returns: true)
    }
}

private final class DateQueryVisitor: SyntaxVisitor {
    var candidates = [ResourceDateQuery]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: ReturnStmtSyntax) {
        if let candidate = ResourceDateQuery(node) {
            candidates.append(candidate)
        }
    }
}
