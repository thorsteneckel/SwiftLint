import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FilePathComponentsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_path_components",
        name: "File Path Components",
        description: "Use FilePath.components when rebuilding filesystem components from a split string",
        rationale: """
            FilePath already exposes its native components, excluding the root. Converting the path to String
            and converting fields back can lose non-UTF-8 filenames or miss a slash followed by a combining mark.
            Use Array(path.components) if the caller needs an array of FilePath.Component values.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func fields(_ identifier: String) -> [Substring] { identifier.split(separator: \"/\") }",
            "import Foundation\nfunc route(_ url: URL) -> [String] { url.pathComponents }",
        ]),
        triggeringExamples: #examples([
            """
            import System
            func parts(_ path: FilePath) -> [FilePath.Component] {
                ↓path.string.split(separator: "/").compactMap { FilePath.Component(String($0)) }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments) else { return [] }
        let finder = ComponentMapVisitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard types[candidate.expression] == ComponentMap.resultType,
                  candidate.symbols.allSatisfy({ token, names in
                      ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments,
                                         requiringSystem: true)?.components == names
                  }), candidate.initializers.allSatisfy({ token, usr in
                      ComponentMap.hasInitializer(usr, at: token, in: path, arguments: compilerArguments)
                  }), candidate.resolvesComponents(bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private struct ComponentMap {
    typealias Symbol = (TokenSyntax, [String])

    static let resultType = "Swift.Array<System.FilePath.Component>"
    static let componentInitializer = "s:6System8FilePathV9ComponentVyAESgSScfc"
    static let substringInitializer = "s:SSySSSshcfc"
    let expression: FunctionCallExprSyntax
    let path: ExprSyntax
    var symbols: [Symbol]
    var initializers = [(TokenSyntax, String)]()

    static func hasInitializer(_ usr: String, at token: TokenSyntax, in path: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        let symbols: [[String: any SourceKitRepresentable]]
        if info["key.kind"]?.isEqualTo("source.lang.swift.ref.struct") == true {
            symbols = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        } else {
            symbols = [info]
        }
        return symbols.contains {
            $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true &&
                $0["key.is_system"]?.isEqualTo(true) == true && $0["key.usr"] as? String == usr
        }
    }

    func resolvesComponents(bytes: [UInt8], path file: URL, arguments: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let text = "Swift.Array((" + path.trimmedDescription + ").components)"
        guard end <= bytes.count,
              let call = Parser.parse(source: text).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = call.detached.with(\.leadingTrivia, .spaces(start))
        guard let array = proposed.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              let member = proposed.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self)
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: file, compilerArguments: arguments) { virtual, args in
            let revised = SourceKitExpressionTypes(file: virtual, compilerArguments: args)
            return revised[proposed] == Self.resultType && Self.hasInitializer(
                "s:SaySayxGqd__c7ElementQyd__RszSTRd__lufc", at: array, in: virtual, arguments: args
            ) && ResolvedSymbolPath(
                at: member.declName.baseName, in: virtual, compilerArguments: args, requiringSystem: true
            )?.components == ["System", "FilePath", "components"]
        }
    }

    mutating func converts(_ transform: ExprSyntax, stringField: Bool) -> Bool {
        if let reference = transform.as(MemberAccessExprSyntax.self), stringField,
           reference.declName.baseName.tokenKind == .keyword(.`init`), let type = reference.base,
           let token = componentName(type) {
            symbols.append((token, ["System", "FilePath", "Component"]))
            initializers.append((reference.declName.baseName, Self.componentInitializer))
            return true
        }
        guard let closure = transform.as(ClosureExprSyntax.self), closure.signature?.capture == nil,
              closure.signature?.attributes.isEmpty != false, let item = closure.statements.onlyElement?.item,
              let expression = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression,
              let call = expression.as(FunctionCallExprSyntax.self),
              let name = componentName(call.calledExpression), let value = onlyArgument(call)
        else { return false }
        let parameter: String
        if let signature = closure.signature {
            guard case let .simpleInput(names) = signature.parameterClause, let name = names.onlyElement
            else { return false }
            parameter = name.name.text
        } else {
            parameter = "$0"
        }
        initializers.append((name, Self.componentInitializer))
        if stringField {
            return value.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter
        }
        guard let cast = value.as(FunctionCallExprSyntax.self),
              ["String", "Swift.String"].contains(cast.calledExpression.trimmedDescription),
              let string = cast.calledExpression.lastToken(viewMode: .sourceAccurate),
              onlyArgument(cast)?.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter else { return false }
        initializers.append((string, Self.substringInitializer))
        return true
    }

    private func onlyArgument(_ call: FunctionCallExprSyntax) -> ExprSyntax? {
        guard call.trailingClosure == nil, let argument = call.arguments.onlyElement, argument.label == nil
        else { return nil }
        return argument.expression
    }

    private func componentName(_ type: ExprSyntax) -> TokenSyntax? {
        guard ["FilePath.Component", "System.FilePath.Component"].contains(type.trimmedDescription) else { return nil }
        return type.lastToken(viewMode: .sourceAccurate)
    }
}

private final class ComponentMapVisitor: SyntaxVisitor {
    var candidates = [ComponentMap]()

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.additionalTrailingClosures.isEmpty,
              let map = node.calledExpression.as(MemberAccessExprSyntax.self),
              map.declName.baseName.text == "compactMap",
              let call = map.base?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let argument = call.arguments.onlyElement,
              argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "/",
              let split = call.calledExpression.as(MemberAccessExprSyntax.self),
              let spelling = split.base?.as(MemberAccessExprSyntax.self), spelling.declName.baseName.text == "string",
              let path = spelling.base else { return }
        let field: [String]
        let stringField: Bool
        switch (split.declName.baseName.text, argument.label?.text) {
        case ("components", "separatedBy"):
            field = ["Foundation", "StringProtocol", "components(separatedBy:)"]
            stringField = true
        case ("split", "separator"):
            field = ["Swift", "String", "split(separator:maxSplits:omittingEmptySubsequences:)"]
            stringField = false
        default: return
        }
        let transform: ExprSyntax
        if let closure = node.trailingClosure, node.arguments.isEmpty {
            transform = ExprSyntax(closure)
        } else if node.trailingClosure == nil, let arg = node.arguments.onlyElement, arg.label == nil {
            transform = arg.expression
        } else {
            return
        }
        var candidate = ComponentMap(expression: node, path: path, symbols: [
            (spelling.declName.baseName, ["System", "FilePath", "string"]),
            (split.declName.baseName, field),
            (map.declName.baseName, ["Swift", "Array", "compactMap(_:)"]),
        ])
        if candidate.converts(transform, stringField: stringField) {
            candidates.append(candidate)
        }
    }
}
