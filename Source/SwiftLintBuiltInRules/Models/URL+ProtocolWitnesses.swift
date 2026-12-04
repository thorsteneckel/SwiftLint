import Foundation
import SourceKittenFramework
import SwiftLintCore

extension URL {
    /// Includes implicit method witnesses for conformances introduced in this file's extensions.
    func methodWitnessUSRs(compilerArguments: [String]) -> Set<String>? {
        relatedDeclarationUSRs(compilerArguments: compilerArguments) {
            $0.kind == "source.lang.swift.decl.function.method.instance"
        }
    }

    /// The compiler can index implicit witnesses in the file that introduces a conformance.
    func relatedDeclarationUSRs(
        compilerArguments: [String], matching accepts: (SourceKittenDictionary) -> Bool
    ) -> Set<String>? {
        let request = Request.index(file: filepath, arguments: compilerArguments)
        guard let response = try? request.sendIfNotDisabled(), response["key.entities"] != nil else { return nil }
        let index = SourceKittenDictionary(response)
        return Set(index.traverseEntitiesDepthFirst { _, entity -> String? in
            guard entity.value["key.related"] != nil, accepts(entity) else { return nil }
            return entity.compilerSymbolIdentifier
        })
    }
}
