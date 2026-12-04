import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Positions at which the compiler selected Swift.Array's standard sequence initializer.
enum StandardArrayInitializers {
    static func positions(in file: SwiftLintFile, path: URL, compilerArguments: [String]) -> Set<AbsolutePosition> {
        let request = Request.index(file: path.filepath, arguments: compilerArguments)
        guard let response = try? request.sendIfNotDisabled() else { return [] }
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  entity.value["key.usr"] as? String == "s:SaySayxGqd__c7ElementQyd__RszSTRd__lufc",
                  let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }
}
