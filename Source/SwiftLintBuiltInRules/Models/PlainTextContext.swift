import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PlainTextContext {
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes

    init(path: URL, arguments: [String]) {
        self.path = path
        self.arguments = arguments
        types = SourceKitExpressionTypes(file: path, compilerArguments: arguments)
    }

    func symbol(at offset: Int) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }

    func identifier(at offset: Int) -> String? {
        symbol(at: offset)?.value["key.usr"] as? String
    }

    func systemIdentifiers(at offset: Int) -> Set<String> {
        guard let info = symbol(at: offset)?.value else { return [] }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return Set(([info] + secondary).compactMap { entry in
            guard entry["key.is_system"]?.isEqualTo(true) == true else { return nil }
            return entry["key.usr"] as? String
        })
    }
}
