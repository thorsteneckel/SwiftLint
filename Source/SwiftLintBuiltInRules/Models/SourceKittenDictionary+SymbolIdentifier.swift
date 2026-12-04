import SwiftLintCore

extension SourceKittenDictionary {
    /// The compiler identifier reported by a SourceKit cursor request.
    var symbolIdentifier: String? { value["key.usr"] as? String }
}
