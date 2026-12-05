import Foundation
import SwiftLintCore

/// Authored content on explicitly configured symbol pages from a DocC archive.
struct ExternalDocCSymbolPages {
    private struct Metadata: Decodable {
        let externalID: String
    }

    private struct Inline: Decodable {
        let type: String
    }

    private struct Block: Decodable {
        let type: String
        let anchor: String?
        let inlineContent: [Inline]?
    }

    private struct Section: Decodable {
        let kind: String
        let content: [Block]?
    }

    private struct Page: Decodable {
        let metadata: Metadata
        let abstract: [Inline]?
        let primaryContentSections: [Section]?
    }

    enum Content { case prose, returnValue }

    private(set) var content = [String: Content]()

    init?(paths: Set<String>) {
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard url.pathExtension == "json", let data = try? Data(contentsOf: url),
                  let page = try? JSONDecoder().decode(Page.self, from: data) else { return nil }
            let id = page.metadata.externalID
            let sections = (page.primaryContentSections ?? []).filter { $0.kind == "content" }
            let paragraphs = sections.flatMap { $0.content ?? [] }
            if content[id] == nil, page.abstract?.isEmpty == false || paragraphs.contains(where: {
                $0.type == "paragraph" && $0.inlineContent?.isEmpty == false
            }) {
                content[id] = .prose
            }
            if sections.contains(where: { section in
                guard let blocks = section.content else { return false }
                return zip(blocks, blocks.dropFirst()).contains {
                    $0.type == "heading" && $0.anchor == "return-value" &&
                        $1.type == "paragraph" && $1.inlineContent?.isEmpty == false
                }
            }) {
                content[id] = .returnValue
            }
        }
    }
}
