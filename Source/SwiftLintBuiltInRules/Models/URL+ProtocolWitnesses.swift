import Foundation
import SourceKittenFramework
import SwiftLintCore

extension URL {
    /// Includes implicit method witnesses for conformances introduced in this file's extensions.
    func methodWitnessUSRs(compilerArguments: [String]) -> Set<String>? {
        let request = Request.index(file: filepath, arguments: compilerArguments)
        guard let response = try? request.sendIfNotDisabled(), response["key.entities"] != nil else { return nil }
        let index = SourceKittenDictionary(response)
        return Set(index.traverseEntitiesDepthFirst { _, entity -> String? in
            guard entity.kind == "source.lang.swift.decl.function.method.instance",
                  entity.value["key.related"] != nil else { return nil }
            return entity.symbolIdentifier
        })
    }
}
