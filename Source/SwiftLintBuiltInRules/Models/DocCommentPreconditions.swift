import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Plain compiler-rendered DocC precondition paragraphs, including inline code.
final class DocCommentPreconditions: NSObject, XMLParserDelegate {
    private var elements = [String]()
    private var paragraph: String?
    private var paragraphs = [String]()

    static func paragraphs(in xml: String) -> [String] {
        let delegate = DocCommentPreconditions()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        return parser.parse() ? delegate.paragraphs : []
    }

    func parser(
        _: XMLParser,
        didStartElement name: String,
        namespaceURI _: String?,
        qualifiedName _: String?,
        attributes _: [String: String]
    ) {
        elements.append(name)
        if elements.suffix(4) == ["CommentParts", "Discussion", "Precondition", "Para"] {
            paragraph = ""
        } else if name != "codeVoice" {
            paragraph = nil
        }
    }

    func parser(_: XMLParser, foundCharacters characters: String) { paragraph?.append(characters) }

    func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
        if name == "Para", var text = paragraph {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.last == "." {
                text.removeLast()
            }
            paragraphs.append(text)
            paragraph = nil
        }
        elements.removeLast()
    }
}
