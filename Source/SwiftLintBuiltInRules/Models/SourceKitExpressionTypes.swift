import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Expression types keyed by the exact UTF-8 byte range reported by SourceKit.
struct SourceKitExpressionTypes {
    private static let requestLock = NSLock()
    private var types = [Range<Int>: Set<String>]()

    init(file: URL, compilerArguments: [String]) {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.expression.type"),
            "key.sourcefile": file.filepath,
            "key.compilerargs": compilerArguments,
            "key.expectedtypes": [String](),
            "key.fully_qualified": 1,
            "key.canonicalize_type": 1,
        ])
        // SourceKit cancels overlapping expression-type requests for the same file, even with cancellation disabled.
        guard let response = Self.requestLock.withLock({ try? request.sendIfNotDisabled() }),
              let entries = response["key.expression_type_list"] as? [[String: any SourceKitRepresentable]]
        else { return }
        for entry in entries {
            guard let start = entry["key.expression_offset"] as? Int64,
                  let length = entry["key.expression_length"] as? Int64,
                  let type = entry["key.expression_type"] as? String else { continue }
            let range = Int(start)..<Int(start + length)
            types[range, default: []].insert(type)
        }
    }

    subscript(expression: some ExprSyntaxProtocol) -> String? {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        return self[start..<expression.endPositionBeforeTrailingTrivia.utf8Offset]
    }

    subscript(range: Range<Int>) -> String? {
        guard let matches = types[range], matches.count == 1 else { return nil }
        return matches.first
    }
}
