import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct CompactMapClassCastRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "compact_map_class_cast",
        name: "Compact Map Class Cast",
        description: "Use compactMap to filter and cast these elements to the same subclass",
        rationale: """
            Filtering an array by class and then forcing every result to that same class repeats the type test.
            A single conditional cast in compactMap keeps the successful references in their original order.
            The analyzer checks an ordinary Swift class hierarchy, the standard collection methods, and the result type.
            A filter alone leaves the original static element type intact.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            class Animal {}
            final class Cat: Animal {}
            func f(_ animals: [Animal]) -> [Animal] { animals.filter { $0 is Cat } }
            """,
            """
            class Animal {}
            final class Cat: Animal {}
            func f(_ animals: [Animal]) -> [Cat?] {
                animals.filter { $0 is Cat }.map { $0 as? Cat }
            }
            """,
            """
            class Animal {}
            final class Cat: Animal {}
            func f(_ animals: [Animal]) -> [Cat] {
                animals.filter { print($0); return $0 is Cat }.map { $0 as! Cat }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            class Animal {}
            final class Cat: Animal {}
            func f(_ animals: [Animal]) -> [Cat] { animals.↓filter { $0 is Cat }.map { $0 as! Cat } }
            """,
            """
            class Animal {}
            final class Cat: Animal {}
            func f(_ animals: ArraySlice<Animal>) -> [Cat] {
                animals.↓filter { value in value is Cat }.map { value in value as! Cat }
            }
            """,
        ]),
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
        guard visitor.sites.isNotEmpty, visitor.classes.isNotEmpty,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.sites.compactMap { site in
            guard site.preserves(classes: visitor.classes, types: types, file: file, arguments: compilerArguments)
            else { return nil }
            let reason = "Replace the type filter and forced cast with 'compactMap { $0 as? \(site.target.text) }'"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: site.position), reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()
        var classes = [Int: NativeClass]()

        override func visitPost(_ node: ClassDeclSyntax) {
            if let type = NativeClass(node) {
                classes[node.name.positionAfterSkippingLeadingTrivia.utf8Offset] = type
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct NativeClass {
    let parent: TokenSyntax?

    init?(_ node: ClassDeclSyntax) {
        guard node.attributes.isEmpty, node.genericParameterClause == nil,
              node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true else { return nil }
        if let inherited = node.inheritanceClause {
            guard let base = inherited.inheritedTypes.onlyElement?.type.as(IdentifierTypeSyntax.self),
                  base.genericArgumentClause == nil else { return nil }
            parent = base.name
        } else {
            parent = nil
        }
    }

    func derives(from element: String, in classes: [Int: Self], path: URL, arguments: [String]) -> Bool {
        var current = self
        var found = false
        var visited = Set<Int>()
        while let parent = current.parent {
            guard let reference = parent.classReference(in: path, arguments: arguments),
                  visited.insert(reference.offset).inserted, let next = classes[reference.offset] else { return false }
            if reference.qualified == element {
                found = true
            }
            current = next
        }
        return found
    }
}

private struct Stage {
    let member: MemberAccessExprSyntax
    let body: ExprSyntax
    let parameter: String

    init?(_ call: FunctionCallExprSyntax, named name: String) {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == name,
              call.additionalTrailingClosures.isEmpty else { return nil }
        let closure: ClosureExprSyntax
        if let trailing = call.trailingClosure, call.arguments.isEmpty {
            closure = trailing
        } else if call.trailingClosure == nil, let argument = call.arguments.onlyElement, argument.label == nil,
                  let value = argument.expression.as(ClosureExprSyntax.self) {
            closure = value
        } else {
            return nil
        }
        if let signature = closure.signature {
            guard signature.capture == nil, signature.attributes.isEmpty, signature.effectSpecifiers == nil,
                  let clause = signature.parameterClause else { return nil }
            if let shorthand = clause.as(ClosureShorthandParameterListSyntax.self)?.onlyElement {
                parameter = shorthand.name.text
            } else if let explicit = clause.as(ClosureParameterClauseSyntax.self)?.parameters.onlyElement,
                      explicit.attributes.isEmpty, explicit.modifiers.isEmpty {
                parameter = (explicit.secondName ?? explicit.firstName).text
            } else {
                return nil
            }
        } else {
            parameter = "$0"
        }
        guard let statement = closure.statements.onlyElement,
              let body = statement.item.as(ExprSyntax.self) ?? statement.item.as(ReturnStmtSyntax.self)?.expression
        else { return nil }
        self.body = body
        self.member = member
    }

    func usesParameter(_ value: ExprSyntax) -> Bool {
        value.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter
    }
}

private struct Site {
    let call: FunctionCallExprSyntax
    let source: DeclReferenceExprSyntax
    let filter: TokenSyntax
    let map: TokenSyntax
    let element: ExprSyntax
    let test: TokenSyntax
    let target: TokenSyntax

    var position: AbsolutePosition { filter.positionAfterSkippingLeadingTrivia }

    init?(_ call: FunctionCallExprSyntax) {
        guard let mapping = Stage(call, named: "map"),
              let filtered = mapping.member.base?.as(FunctionCallExprSyntax.self),
              let selector = Stage(filtered, named: "filter"),
              let source = selector.member.base?.as(DeclReferenceExprSyntax.self),
              let check = selector.body.as(IsExprSyntax.self), selector.usesParameter(check.expression),
              let checked = check.type.as(IdentifierTypeSyntax.self), checked.genericArgumentClause == nil,
              let cast = mapping.body.as(AsExprSyntax.self),
              cast.questionOrExclamationMark?.tokenKind == .exclamationMark,
              mapping.usesParameter(cast.expression), let converted = cast.type.as(IdentifierTypeSyntax.self),
              converted.genericArgumentClause == nil else { return nil }
        self.call = call
        self.source = source
        filter = selector.member.declName.baseName
        map = mapping.member.declName.baseName
        test = checked.name
        target = converted.name
        element = check.expression
    }

    func preserves(
        classes: [Int: NativeClass], types: SourceKitExpressionTypes, file: SwiftLintFile, arguments: [String]
    ) -> Bool {
        let startOffset = source.positionAfterSkippingLeadingTrivia.utf8Offset
        guard let path = file.path, let original = types[call], let item = types[element],
              let collection = types[source],
              ["Swift.Array<\(item)>", "Swift.ArraySlice<\(item)>"].contains(collection),
              let checked = test.classReference(in: path, arguments: arguments),
              let converted = target.classReference(in: path, arguments: arguments), checked.offset == converted.offset,
              original == "Swift.Array<\(converted.qualified)>", let subtype = classes[converted.offset],
              subtype.derives(from: item, in: classes, path: path, arguments: arguments),
              filter.refersToStandardLibrarySymbol(named: "filter(_:)", in: path, compilerArguments: arguments),
              map.refersToStandardLibrarySymbol(named: "map(_:)", in: path, compilerArguments: arguments),
              let variable = path.symbol(at: startOffset, arguments: arguments, kind: "var.local") else { return false }
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let prefix = source.baseName.text + "."
        let method = prefix + "compactMap { $0 as? "
        let replacement = method + target.text + " }"
        var contents = file.contents
        let bytes = contents.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: call.endPositionBeforeTrailingTrivia.utf8Offset,
                                      limitedBy: bytes.endIndex) else { return false }
        contents.replaceSubrange(lower..<upper, with: replacement)
        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let types = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
            let result = start..<(start + replacement.utf8.count)
            guard types[result] == original, types[start..<(start + prefix.utf8.count - 1)] == collection,
                  virtual.symbol(at: start, arguments: inputs, kind: "var.local") == variable,
                  virtual.symbol(at: start + method.utf8.count, arguments: inputs, kind: "class") == converted.usr
            else { return false }
            let cursor = virtual.cursor(at: start + prefix.utf8.count, arguments: inputs)
            return cursor?["key.is_system"]?.isEqualTo(true) == true &&
                cursor?["key.modulename"]?.isEqualTo("Swift") == true &&
                cursor?["key.name"]?.isEqualTo("compactMap(_:)") == true
        }
    }
}

private extension TokenSyntax {
    func classReference(in path: URL, arguments: [String]) -> (offset: Int, qualified: String, usr: String)? {
        let start = positionAfterSkippingLeadingTrivia.utf8Offset
        guard let info = path.cursor(at: start, arguments: arguments),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.class") == true,
              let module = info["key.modulename"] as? String, let name = info["key.name"] as? String,
              let usr = info["key.usr"] as? String, let source = info["key.filepath"] as? String,
              let offset = info["key.offset"] as? Int64,
              source == path.filepath ||
                  URL(fileURLWithPath: source).resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        else { return nil }
        return (Int(offset), module + "." + name, usr)
    }
}

private extension URL {
    func cursor(at position: Int, arguments: [String]) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(file: filepath, offset: ByteCount(position), arguments: arguments)
            .sendIfNotDisabled()
    }

    func symbol(at position: Int, arguments: [String], kind: String) -> String? {
        guard let info = cursor(at: position, arguments: arguments),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref." + kind) == true else { return nil }
        return info["key.usr"] as? String
    }
}
