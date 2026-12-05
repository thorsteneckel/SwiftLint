import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Resolves Foundation file APIs and proves local file URL origins through immutable bindings.
struct FoundationFileSymbols {
    let path: URL
    let arguments: [String]

    func isLocalURL(_ expression: ExprSyntax, constants: FileLocalConstants) -> Bool {
        var current = expression
        var visited = Set<Int>()
        while let value = constants.value(of: current, in: path, arguments: arguments, visited: &visited) {
            guard let call = value.as(FunctionCallExprSyntax.self) else { return isFileManagerDirectory(value) }
            guard let first = call.arguments.first, isSafePath(first.expression, constants: constants),
                  let token = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return false }
            if let label = first.label?.text, ["fileURLWithPath", "filePath"].contains(label) {
                guard call.arguments.allSatisfy({ argument in
                    argument.label?.text != "relativeTo" || argument.expression.is(NilLiteralExprSyntax.self)
                }) else { return false }
                return isFoundation(token, owner: .url) { $0.hasPrefix("init(\(label):") }
            }
            guard let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base,
                  isFoundation(token, owner: .url, matching: {
                      $0.hasPrefix("appendingPathComponent(") || $0 == "appending(path:directoryHint:)"
                  }) else { return false }
            current = base
        }
        return false
    }

    private func isSafePath(_ expression: ExprSyntax, constants: FileLocalConstants) -> Bool {
        var visited = Set<Int>()
        let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
        return !text.utf8.contains(0)
    }

    func isKnownManager(_ expression: ExprSyntax, constants: FileLocalConstants) -> Bool {
        var visited = Set<Int>()
        guard let value = constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        else { return false }
        if isDefaultManager(value) {
            return true
        }
        guard let call = value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil
        else { return false }
        return isManagerType(call.calledExpression)
    }

    private func isFileManagerDirectory(_ expression: ExprSyntax) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self), let manager = member.base,
              isDefaultManager(manager) else { return false }
        return isFoundation(member.declName.baseName, owner: .manager) {
            ["temporaryDirectory", "homeDirectoryForCurrentUser"].contains($0)
        }
    }

    private func isDefaultManager(_ expression: ExprSyntax) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self), let type = member.base,
              member.declName.baseName.text == "default", isManagerType(type) else { return false }
        return isFoundation(member.declName.baseName, owner: .manager) { $0 == "default" }
    }

    private func isManagerType(_ expression: ExprSyntax) -> Bool {
        let name: TokenSyntax?
        if let member = expression.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Foundation" {
            name = member.declName.baseName
        } else {
            name = expression.as(DeclReferenceExprSyntax.self)?.baseName
        }
        guard let name, name.text == "FileManager" else { return false }
        return isFoundation(name, owner: .manager) { $0 == "FileManager" }
    }

    func isFoundation(_ token: TokenSyntax, owner: FoundationFileOwner, matching matches: (String) -> Bool) -> Bool {
        guard let response = cursor(token) else { return false }
        var selected = [response]
        // A constructor spelled as a type name is the secondary symbol of that type reference.
        let typeReferences = [
            "source.lang.swift.ref.class",
            "source.lang.swift.ref.struct",
            "source.lang.swift.ref.typealias",
        ]
        if let kind = response["key.kind"] as? String, typeReferences.contains(kind),
           let secondary = response["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] {
            selected.append(contentsOf: secondary)
        }
        return selected.contains { symbol in
            guard symbol["key.is_system"]?.isEqualTo(true) == true,
                  let name = symbol["key.name"] as? String, matches(name),
                  let module = symbol["key.modulename"] as? String, let usr = symbol["key.usr"] as? String,
                  module == "Foundation" || module.hasPrefix("Foundation.") || module == "FoundationEssentials"
            else { return false }
            return owner.recognizes(usr)
        }
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}

enum FoundationFileOwner {
    case handle, url, manager

    func recognizes(_ usr: String) -> Bool {
        switch self {
        case .handle: usr.hasPrefix("c:objc(cs)NSFileHandle(") || usr.hasPrefix("s:10Foundation10FileHandleC")
        case .url: usr.hasPrefix("s:10Foundation3URLV") || usr.hasPrefix("s:20FoundationEssentials3URLV")
        case .manager:
            usr == "c:objc(cs)NSFileManager" || usr.hasPrefix("c:objc(cs)NSFileManager(") ||
                usr.hasPrefix("s:10Foundation11FileManagerC") || usr.hasPrefix("s:20FoundationEssentials11FileManagerC")
        }
    }
}
