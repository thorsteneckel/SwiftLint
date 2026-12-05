import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Tracks immutable local bytes supplied by a literal HTTP(S) URL or a URLSession data result.
struct HTTPSDataSources {
    let path: URL
    let arguments: [String]
    private(set) var constants = FileLocalConstants()
    private var downloadedTuples = [Int: FunctionCallExprSyntax]()
    private var parameters = Set<Int>()

    init(path: URL, arguments: [String]) {
        self.path = path
        self.arguments = arguments
    }

    mutating func record(_ node: FunctionParameterSyntax) {
        let name = node.secondName ?? node.firstName
        parameters.insert(name.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    mutating func record(_ binding: OptionalBindingConditionSyntax) {
        constants.record(binding)
    }

    mutating func record(_ node: VariableDeclSyntax) {
        constants.record(node)
        guard node.bindingSpecifier.text == "let", node.attributes.isEmpty else { return }
        for binding in node.bindings {
            guard let tuple = binding.pattern.as(TuplePatternSyntax.self), tuple.elements.count == 2,
                  let name = tuple.elements.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let value = binding.initializer?.value, let call = value.downloadCall
            else { continue }
            downloadedTuples[name.positionAfterSkippingLeadingTrivia.utf8Offset] = call
        }
    }

    func symbol(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)
    }

    func isHTTPSData(_ bytes: ExprSyntax) -> Bool {
        isData(bytes, schemes: ["https"])
    }

    func isNetworkData(_ bytes: ExprSyntax) -> Bool {
        isData(bytes, schemes: ["http", "https"])
    }

    func isExternalData(_ bytes: ExprSyntax, configured: Set<String>) -> Bool {
        if isNetworkData(bytes) {
            return true
        }
        guard !configured.isEmpty else { return false }
        var current = bytes
        var visited = Set<Int>()
        while let name = current.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = constants.initializer(for: name, in: path, arguments: arguments) {
                guard visited.insert(binding.offset).inserted else { return false }
                current = binding.expression
                continue
            }
            guard let info = cursor(name), path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  let offset = info["key.offset"] as? Int64, parameters.contains(Int(offset)) else { return false }
            return matches(name, configured)
        }
        guard let call = current.downloadCall, let name = call.calledExpression.lastToken(viewMode: .sourceAccurate)
        else { return false }
        return matches(name, configured)
    }

    private func matches(_ name: TokenSyntax, _ configured: Set<String>) -> Bool {
        guard let symbol = ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments) else { return false }
        return configured.contains(symbol.components.joined(separator: "."))
    }

    private func isData(_ bytes: ExprSyntax, schemes: Set<String>) -> Bool {
        var current = bytes
        var visited = Set<Int>()
        while let reference = current.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = constants.initializer(for: reference, in: path, arguments: arguments) {
                guard visited.insert(binding.offset).inserted else { return false }
                current = binding.expression
            } else {
                let info = cursor(reference)
                guard path.matchesSourceKitFilePath(info?["key.filepath"] as? String),
                      let offset = info?["key.offset"] as? Int64,
                      let call = downloadedTuples[Int(offset)] else { return false }
                return isSessionDownload(call, schemes: schemes)
            }
        }
        guard let call = current.downloadCall, let argument = call.arguments.onlyElement,
              argument.label?.text == "contentsOf", isInitializer(call, on: "Data", name: "init(contentsOf:options:)")
        else { return false }
        return isURL(argument.expression, schemes: schemes)
    }

    private func isSessionDownload(_ call: FunctionCallExprSyntax, schemes: Set<String>) -> Bool {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              let shared = method.base?.as(MemberAccessExprSyntax.self),
              let type = shared.base?.lastToken(viewMode: .sourceAccurate),
              let argument = call.arguments.onlyElement, argument.label?.text == "from",
              symbol(type)?.components == ["Foundation", "URLSession"],
              symbol(shared.declName.baseName)?.components == ["Foundation", "URLSession", "shared"],
              symbol(method.declName.baseName)?.components == ["Foundation", "URLSession", "data(from:delegate:)"]
        else { return false }
        return isURL(argument.expression, schemes: schemes)
    }

    private func isURL(_ expression: ExprSyntax, schemes: Set<String>) -> Bool {
        var visited = Set<Int>()
        guard let origin = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        else { return false }
        let value = origin.as(ForceUnwrapExprSyntax.self)?.expression ?? origin
        guard let call = value.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
              argument.label?.text == "string", isInitializer(call, on: "URL", name: "init(string:)"),
              let literal = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let url = URLComponents(string: literal), let scheme = url.scheme?.lowercased(), schemes.contains(scheme),
              let host = url.host, host.isNotEmpty else { return false }
        return true
    }

    private func isInitializer(_ call: FunctionCallExprSyntax, on type: String, name: String) -> Bool {
        guard let token = call.calledExpression.lastToken(viewMode: .sourceAccurate), let info = cursor(token)
        else { return false }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([info] + secondary).contains { entry in
            guard entry["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true,
                  entry["key.is_system"]?.isEqualTo(true) == true, entry["key.name"]?.isEqualTo(name) == true,
                  let module = entry["key.modulename"] as? String,
                  ["Foundation", "FoundationEssentials"].contains(module),
                  let usr = entry["key.usr"] as? String else { return false }
            return ["Foundation", "FoundationEssentials"].contains {
                usr.hasPrefix("s:\($0.utf8.count)\($0)\(type.utf8.count)\(type)V")
            }
        }
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        return try? request.sendIfNotDisabled()
    }
}

private extension ExprSyntax {
    var downloadCall: FunctionCallExprSyntax? {
        if let attempt = `as`(TryExprSyntax.self) {
            return attempt.expression.downloadCall
        }
        if let awaited = `as`(AwaitExprSyntax.self) {
            return awaited.expression.downloadCall
        }
        return `as`(FunctionCallExprSyntax.self)
    }
}
