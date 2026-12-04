import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocCSetextHeadingRule: AnalyzerRule {
    var configuration = DocCSetextHeadingConfiguration()

    private static let exampleConfig = ["setext_sections": ["Discussion"]]

    static let description = RuleDescription(
        identifier: "docc_setext_heading",
        name: "DocC Setext Heading",
        description: "Place a configured Setext section's underline directly below its title",
        rationale: """
            Configure `setext_sections` only for titles your project marks with a Setext underline.
            A blank documentation line can turn the underline into a thematic break or a paragraph of
            equals signs. The analyzer compares the compiler's rendered documentation before and after
            removing that blank line and verifies the heading level and the surrounding content.
            """,
        kind: .style,
        nonTriggeringExamples: [
            "/// Summary.\n///\n/// Discussion\n/// ---\n/// Body.\nfunc read() {}"
                .asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            "/// Summary.\n///\n/// Discussion\n///\n/// ↓---\n/// Body.\nfunc read() {}"
                .asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let titles = configuration.setextSections
        guard titles.isNotEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        return CompiledDocComment.attached(in: file).flatMap { doc -> [StyleViolation] in
            let lines = doc.lines
            var heading: CompiledDocComment.Line?
            var blank: CompiledDocComment.Line?
            var findings = [StyleViolation]()
            for line in lines {
                if line.text.isEmpty, let heading, heading.group == line.group {
                    blank = line
                    continue
                }
                if let title = heading, let blank, title.group == line.group,
                   let level = Self.level(underline: line.text) {
                    let bytes = file.contents.utf8
                    let start = bytes.index(bytes.startIndex, offsetBy: title.end.utf8Offset)
                    let end = bytes.index(bytes.startIndex, offsetBy: blank.end.utf8Offset)
                    if let space = String(bytes: bytes[start..<end], encoding: .utf8),
                       doc.verify(replacing: .init(text: space, start: title.end), with: "", in: file,
                                  arguments: compilerArguments, comparing: { before, after in
                                      Self.becomesHeading(title.text, underline: line.text, level: level,
                                                          before: before, after: after)
                                  }) {
                        let location = Location(file: file, position: line.contentStart)
                        let violation = StyleViolation(ruleDescription: Self.description,
                                                       severity: configuration.severity,
                                                       location: location)
                        findings.append(violation)
                    }
                }
                let simple = line.text.allSatisfy { $0.isLetter || $0.isNumber || $0 == " " }
                heading = simple && titles.contains(line.text) ? line : nil
                blank = nil
            }
            return findings
        }
    }

    private static func level(underline: String) -> Int? {
        guard let marker = underline.first, underline.count >= 3, underline.allSatisfy({ $0 == marker })
        else { return nil }
        switch marker {
        case "=": return 1
        case "-": return 2
        default: return nil
        }
    }

    private static func becomesHeading(
        _ title: String, underline: String, level: Int, before: String, after: String
    ) -> Bool {
        let paragraph = "<Para>\(title)</Para>"
        let divider = level == 2 ? "<rawHTML><![CDATA[<hr/>]]></rawHTML>" : "<Para>\(underline)</Para>"
        let heading = "<rawHTML><![CDATA[<h\(level)>]]></rawHTML>\(title)<rawHTML><![CDATA[</h\(level)>]]></rawHTML>"
        return CompiledDocComment.changes(before, to: after, replacing: paragraph + divider, with: heading) ||
            CompiledDocComment.changes(before, to: after,
                                       replacing: "<Abstract>" + paragraph + "</Abstract><Discussion>" + divider,
                                       with: "<Discussion>" + heading)
    }
}
