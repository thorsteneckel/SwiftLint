import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Resolves SDK declarations, including the constructor selected at a type name in a call.
struct AppleCryptoSymbols {
    let path: URL
    let arguments: [String]

    func identifier(of expression: ExprSyntax, selectingConstructor: Bool = false) -> String? {
        guard let token = expression.lastToken(viewMode: .sourceAccurate) else { return nil }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true
        else { return nil }
        if selectingConstructor,
           let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] {
            let constructors = secondary.filter {
                $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true
            }
            if !constructors.isEmpty {
                return constructors.onlyElement?["key.usr"] as? String
            }
        }
        return info["key.usr"] as? String
    }
}
