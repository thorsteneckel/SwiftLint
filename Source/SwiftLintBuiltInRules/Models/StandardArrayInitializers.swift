import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Standard Array sequence initializers whose receiver can be removed without evaluating user code.
enum StandardArrayInitializers {
    static func positions(in file: SwiftLintFile, path: URL, compilerArguments: [String]) -> Set<AbsolutePosition> {
        let request = Request.index(file: path.filepath, arguments: compilerArguments)
        guard let response = try? request.sendIfNotDisabled() else { return [] }
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  entity.value["key.usr"] as? String == "s:SaySayxGqd__c7ElementQyd__RszSTRd__lufc",
                  let line = entity.line, let column = entity.column else { return nil }
            let position = file.locationConverter.position(ofLine: Int(line), column: Int(column))
            guard let token = file.syntaxTree.token(at: position) else { return nil }
            if token.text == "init" {
                guard let member = token.parent?.parent?.as(MemberAccessExprSyntax.self) else { return nil }
                if let receiver = member.base, !isType(receiver, path: path, arguments: compilerArguments) {
                    return nil
                }
            }
            return position
        })
    }

    private static func isType(_ expression: ExprSyntax, path: URL, arguments: [String]) -> Bool {
        if expression.is(ArrayExprSyntax.self) {
            return true
        }
        if let specialization = expression.as(GenericSpecializationExprSyntax.self) {
            return isType(specialization.expression, path: path, arguments: arguments)
        }
        let name: TokenSyntax
        if let member = expression.as(MemberAccessExprSyntax.self) {
            guard let base = member.base, isType(base, path: path, arguments: arguments) else { return false }
            name = member.declName.baseName
            if name.tokenKind == .keyword(.self) {
                return true
            }
        } else {
            guard let reference = expression.as(DeclReferenceExprSyntax.self) else { return false }
            name = reference.baseName
        }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let response = try? request.sendIfNotDisabled(), let kind = response["key.kind"] as? String
        else { return false }
        return typeReferences.contains(kind)
    }

    private static let typeReferences: Set<String> = [
        "source.lang.swift.ref.module",
        "source.lang.swift.ref.struct",
        "source.lang.swift.ref.class",
        "source.lang.swift.ref.enum",
        "source.lang.swift.ref.protocol",
        "source.lang.swift.ref.typealias",
        "source.lang.swift.ref.generic_type_param",
    ]
}
