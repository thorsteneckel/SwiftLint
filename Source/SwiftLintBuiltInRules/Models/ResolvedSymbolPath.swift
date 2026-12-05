import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A path such as `Foundation.ProcessInfo.environment` from the compiler's symbol graph.
struct ResolvedSymbolPath {
    struct Introduction {
        let platform: String
        let major: Int
        let minor: Int
        let patch: Int

        var version: String { "\(major).\(minor)" + (patch == 0 ? "" : ".\(patch)") }
    }

    let components: [String]
    let preciseIdentifier: String
    let declarationText: String?
    let ownerIdentifier: String?
    private let fragments: [Graph.Fragment]
    let isPublicAPI: Bool
    let isIndependentDeclarationAtToken: Bool
    let isMainActorIsolated: Bool
    let introduction: Introduction?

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
        preciseIdentifier = usr
        isPublicAPI = ["public", "open"].contains(symbol.accessLevel?.value ?? "") &&
            (symbol.spi == nil || symbol.spi?.value == false)
        isIndependentDeclarationAtToken = info["key.decl_lang"] as? String == "source.lang.swift" &&
            (info["key.kind"] as? String)?.hasPrefix("source.lang.swift.decl.") == true &&
            file.matchesSourceKitFilePath(info["key.filepath"] as? String) &&
            info["key.offset"] as? Int64 == Int64(token.positionAfterSkippingLeadingTrivia.utf8Offset) &&
            info["key.overrides"] == nil
        fragments = symbol.declarationFragments?.value ?? []
        declarationText = symbol.declarationFragments?.value?.map(\.spelling).joined()
        ownerIdentifier = graph.relationships?.value?.first { $0.kind == "memberOf" && $0.source == usr }?.target
        let declarationKeywords = ["func", "init", "deinit", "var", "let", "subscript"]
        let attributes = symbol.declarationFragments?.value?.prefix { fragment in
            fragment.kind != "keyword" || !declarationKeywords.contains(fragment.spelling)
        }
        isMainActorIsolated = attributes?.contains {
            $0.kind == "attribute" && $0.preciseIdentifier == "s:ScM"
        } == true
        components = [graph.module.name] + symbol.pathComponents
        if let domain = graph.module.platform?.value?.availabilityDomain,
           let entry = symbol.availability?.value?.first(where: { $0.domain == domain }),
           entry.isUnconditionallyUnavailable?.value != true, entry.obsoleted == nil, let version = entry.introduced {
            introduction = Introduction(platform: domain, major: version.major, minor: version.minor ?? 0,
                                        patch: version.patch ?? 0)
        } else {
            introduction = nil
        }
    }

    /// Returns the unique precise identifier of a type spelling in the declaration's signature.
    func typeIdentifier(named name: String) -> String? {
        Set(fragments.filter { $0.kind == "typeIdentifier" && $0.spelling == name }.compactMap(\.preciseIdentifier))
            .onlyElement
    }
}

private struct Graph: Decodable {
    struct Relationship: Decodable {
        let kind: String
        let source: String
        let target: String
    }

    /// Unknown or older metadata may still provide a usable module name and symbol path.
    struct Metadata<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: any Decoder) {
            value = try? Value(from: decoder)
        }
    }

    struct Module: Decodable {
        let name: String
        let platform: Metadata<Platform>?
    }

    struct Platform: Decodable {
        let operatingSystem: OperatingSystem?
        let environment: String?

        var availabilityDomain: String? {
            switch operatingSystem?.name {
            case "macosx", "macos": return "macOS"
            case "ios": return environment == "macabi" ? "macCatalyst" : "iOS"
            case "tvos": return "tvOS"
            case "watchos": return "watchOS"
            case "xros": return "visionOS"
            default: return nil
            }
        }
    }

    struct OperatingSystem: Decodable {
        let name: String
    }

    struct Availability: Decodable {
        let domain: String
        let introduced: Version?
        let obsoleted: Version?
        let isUnconditionallyUnavailable: Metadata<Bool>?
    }

    struct Version: Decodable {
        let major: Int
        let minor: Int?
        let patch: Int?
    }

    struct Symbol: Decodable {
        let accessLevel: Metadata<String>?
        let spi: Metadata<Bool>?
        let identifier: SymbolIdentifier
        let pathComponents: [String]
        let declarationFragments: Metadata<[Fragment]>?
        let availability: Metadata<[Availability]>?
    }

    struct Fragment: Decodable {
        let kind: String
        let spelling: String
        let preciseIdentifier: String?
    }

    struct SymbolIdentifier: Decodable {
        let precise: String
    }

    let module: Module
    let symbols: [Symbol]
    let relationships: Metadata<[Relationship]>?
}
