import SwiftLintCore

extension SourceKittenDictionary {
    /// The compiler's unified symbol resolution identifier for a cursor, secondary symbol, or index entity.
    var compilerSymbolIdentifier: String? { value["key.usr"] as? String }
}
