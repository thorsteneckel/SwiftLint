import Foundation
import SwiftLintCore

/// Direct string units that Xcode compiles from a main-bundle, version 1.0 string catalog.
struct FormatStringCatalog: Decodable {
    struct Entry: Decodable {
        let localizations: [String: Localization]?
    }

    private struct Unit: Decodable {
        let state: String
        let value: String
    }

    private enum LocalizationKey: String, CodingKey {
        case stringUnit, substitutions, variations
    }

    struct Localization: Decodable {
        let format: String?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: LocalizationKey.self)
            let unit = try container.decodeIfPresent(Unit.self, forKey: .stringUnit)
            format = unit?.state == "translated" && !container.contains(.substitutions) &&
                !container.contains(.variations) ? unit?.value : nil
        }
    }

    let strings: [String: Entry]
    private let version: String

    static func tables(at paths: Set<String>, named requested: Set<String>) -> [String: Self] {
        let files = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
            .filter {
                $0.pathExtension == "xcstrings" && requested.contains($0.deletingPathExtension().lastPathComponent)
            }
        return Dictionary(grouping: files, by: { $0.deletingPathExtension().lastPathComponent }).compactMapValues {
            guard let url = $0.onlyElement, let data = try? Data(contentsOf: url),
                  let catalog = try? JSONDecoder().decode(Self.self, from: data), catalog.version == "1.0"
            else { return nil }
            return catalog
        }
    }
}
