import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Resolves configured protocol writers and compatibility routines by their unique declaration identifiers.
struct CryptoProtectionContext {
    enum Purpose { case creation, compatibility, unspecified }

    let symbols: AppleCryptoSymbols
    let creation: Set<String>
    let compatibility: Set<String>

    func purpose(of call: FunctionCallExprSyntax) -> Purpose {
        guard !creation.isEmpty || !compatibility.isEmpty else { return .unspecified }
        var ancestor = call.parent
        var insideClosure = false
        while let node = ancestor {
            if let name = node.as(FunctionDeclSyntax.self)?.name ?? node.as(InitializerDeclSyntax.self)?.initKeyword ??
                node.as(AccessorDeclSyntax.self)?.accessorSpecifier {
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: symbols.path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia),
                    arguments: symbols.arguments
                )
                guard let usr = (try? request.sendIfNotDisabled())?["key.usr"] as? String else { return .unspecified }
                if compatibility.contains(usr) {
                    return .compatibility
                }
                if !insideClosure, creation.contains(usr) {
                    return .creation
                }
                return .unspecified
            }
            if node.is(ClosureExprSyntax.self) {
                insideClosure = true
            }
            ancestor = node.parent
        }
        return .unspecified
    }

    static func valid(_ identifiers: Set<String>) -> Bool {
        identifiers.allSatisfy {
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }
    }
}
