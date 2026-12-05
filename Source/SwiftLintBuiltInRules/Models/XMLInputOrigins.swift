import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Resolves XML input origins and Foundation option names in the active compilation.
struct XMLInputOrigins {
    var constants = FileLocalConstants()
    var parameters = Set<Int>()

    mutating func record(_ parameter: FunctionParameterSyntax) {
        let name = parameter.secondName ?? parameter.firstName
        parameters.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func isExternal(
        _ input: ExprSyntax, networkURL: Bool, configured: Set<String>, path: URL, arguments: [String]
    ) -> Bool {
        var current = input
        var seen = Set<Int>()
        while let reference = current.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = constants.initializer(for: reference, in: path, arguments: arguments) {
                guard seen.insert(binding.offset).inserted else { return false }
                current = binding.expression
                continue
            }
            guard !configured.isEmpty else { return false }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(reference.positionAfterSkippingLeadingTrivia),
                arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(),
                  path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  let offset = info["key.offset"] as? Int64, parameters.contains(Int(offset)),
                  let name = ResolvedSymbolPath(at: reference, in: path, compilerArguments: arguments)
            else { return false }
            return configured.contains(name.components.joined(separator: "."))
        }
        let source = current.as(ForceUnwrapExprSyntax.self)?.expression ?? current
        guard let call = source.as(FunctionCallExprSyntax.self),
              let callee = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return false }
        if !configured.isEmpty, let name = ResolvedSymbolPath(at: callee, in: path, compilerArguments: arguments),
           configured.contains(name.components.joined(separator: ".")) {
            return true
        }
        guard networkURL, let item = call.arguments.onlyElement, let label = item.label, label.text == "string",
              let text = item.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let url = URLComponents(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false else { return false }
        return Self.isFoundation(label, named: ["URL", "init(string:)"], path: path, arguments: arguments)
    }

    static func isFoundation(_ token: TokenSyntax, named expected: [String], path: URL, arguments: [String]) -> Bool {
        guard let name = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true),
              let module = name.components.first,
              ["Foundation", "FoundationEssentials", "FoundationXML"].contains(module) else { return false }
        return name.components.dropFirst().elementsEqual(expected)
    }
}
