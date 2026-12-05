import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

extension SourceKitExpressionTypes {
    // SourceKit can fold a literal constructor and report only the type of the enclosed literal.
    func formatArgumentType(of expression: ExprSyntax, in path: URL, arguments: [String]) -> String? {
        if let type = self[expression] {
            return type
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let symbol = try? request.sendIfNotDisabled(), symbol["key.is_system"]?.isEqualTo(true) == true,
              let module = symbol["key.modulename"] as? String,
              ["Swift", "Foundation", "CoreFoundation"].contains(module),
              let kind = symbol["key.kind"] as? String, ["source.lang.swift.ref.struct", "source.lang.swift.ref.class"]
                .contains(kind), symbol["key.typename"] as? String == name.text + ".Type" else { return nil }
        return module + "." + name.text
    }
}
