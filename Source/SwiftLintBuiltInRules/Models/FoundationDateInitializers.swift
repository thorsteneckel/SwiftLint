import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Locations at which the compiler selected Foundation's zero-argument Date initializer.
enum FoundationDateInitializers {
    static func positions(in file: SwiftLintFile, path: URL, arguments: [String]) -> Set<AbsolutePosition> {
        guard let response = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
        else { return [] }
        let constructors = ["s:10Foundation4DateVACycfc", "s:20FoundationEssentials4DateVACycfc"]
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  let usr = entity.symbolIdentifier, constructors.contains(usr),
                  let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }
}
