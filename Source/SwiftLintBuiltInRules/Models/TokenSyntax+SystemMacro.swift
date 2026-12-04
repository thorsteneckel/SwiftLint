import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

extension TokenSyntax {
    /// Resolve an attribute's macro declaration in a toolchain-supplied module.
    func systemMacroUSR(in file: URL, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let symbol = try? request.sendIfNotDisabled(),
              symbol["key.kind"]?.isEqualTo("source.lang.swift.ref.macro") == true,
              symbol["key.is_system"]?.isEqualTo(true) == true else { return nil }
        return symbol["key.usr"] as? String
    }
}
