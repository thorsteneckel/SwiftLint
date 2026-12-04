import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A path such as `Foundation.ProcessInfo.environment` from the compiler's symbol graph.
struct ResolvedSymbolPath {
    let components: [String]

    init?(at token: TokenSyntax, in file: URL, compilerArguments: [String], requiringSystem: Bool = false) {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.cursorinfo"),
            "key.name": file.filepath,
            "key.sourcefile": file.filepath,
            "key.offset": Int64(token.positionAfterSkippingLeadingTrivia.utf8Offset),
            "key.compilerargs": compilerArguments,
            "key.cancel_on_subsequent_request": 0,
            "key.retrieve_symbol_graph": 1,
        ])
        guard let info = try? request.sendIfNotDisabled(),
              !requiringSystem || info["key.is_system"]?.isEqualTo(true) == true,
              let usr = info["key.usr"] as? String,
              let json = info["key.symbol_graph"] as? String,
              let graph = try? JSONDecoder().decode(Graph.self, from: Data(json.utf8)),
              let symbol = graph.symbols.first(where: { $0.identifier.precise == usr }) else { return nil }
        components = [graph.module.name] + symbol.pathComponents
    }
}

private struct Graph: Decodable {
    struct Module: Decodable {
        let name: String
    }

    struct Symbol: Decodable {
        let identifier: SymbolIdentifier
        let pathComponents: [String]
    }

    struct SymbolIdentifier: Decodable {
        let precise: String
    }

    let module: Module
    let symbols: [Symbol]
}
