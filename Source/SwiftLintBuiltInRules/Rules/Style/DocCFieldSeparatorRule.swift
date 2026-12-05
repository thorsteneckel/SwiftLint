import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocCFieldSeparatorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_field_separator",
        name: "DocC Field Separator",
        description: "Use a colon to separate this documentation field from its description",
        rationale: """
            A dash after Returns or Throws leaves the text in a Markdown list. A missing colon can also
            turn a parameter description into part of its name or leave a Parameters list in Discussion.
            The rule asks the compiler to render the existing and proposed documentation. It reports when
            the text moves into the matching field for the function's signature and the remaining markup
            stays the same. Headings, ordinary prose and code examples may use their own punctuation.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Summary.\n///\n/// - Returns: The value.\nfunc value() -> Int { 1 }",
            "/// Summary.\n///\n/// ## Returns\nfunc value() -> Int { 1 }",
        ]),
        triggeringExamples: #examples([
            "/// Summary.\n///\n/// - Returns ↓— The value.\nfunc value() -> Int { 1 }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        return CompiledDocComment.attached(in: file).flatMap { doc -> [StyleViolation] in
            guard let function = doc.name.parent?.as(FunctionDeclSyntax.self) else { return [] }
            let signature = function.signature
            let parameters = Set(signature.parameterClause.parameters.map { ($0.secondName ?? $0.firstName).text })
            return doc.comments.flatMap { piece in
                let block = piece.text.hasPrefix("/**")
                let body = piece.text.dropFirst(3).dropLast(block ? 2 : 0)
                return body.split(whereSeparator: \.isNewline).compactMap { line -> StyleViolation? in
                    var content = line.drop(while: \.isWhitespace)
                    if block, content.first == "*" {
                        content = content.dropFirst().drop(while: \.isWhitespace)
                    }
                    guard content.hasPrefix("- "), let candidate = Candidate(
                        line: content.dropFirst(2), signature: signature, parameters: parameters
                    ) else { return nil }
                    var edited = piece.text
                    edited.replaceSubrange(candidate.separator, with: ":")
                    guard doc.verify(replacing: piece, with: edited, in: file,
                                     arguments: compilerArguments, comparing: candidate.becomesField)
                    else { return nil }
                    let offset = piece.text[..<candidate.marker].utf8.count
                    let location = Location(file: file, position: piece.start.advanced(by: offset))
                    return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                          location: location)
                }
            }
        }
    }
}

private extension DocCFieldSeparatorRule {
    struct Candidate {
        let field: String
        let parameter: String?
        let parameters: Set<String>
        let separator: Range<String.Index>
        let marker: String.Index
        let prefix: String
        let text: String

        init?(line: Substring, signature: FunctionSignatureSyntax, parameters: Set<String>) {
            self.parameters = parameters
            let word = line.prefix(while: \.isLetter)
            field = String(word)
            guard let header = Self.header(for: word, in: line, signature: signature, parameters: parameters)
            else { return nil }
            let remaining = header.remaining
            if field == "Parameters" {
                parameter = nil
                separator = word.endIndex..<word.endIndex
                marker = word.endIndex
                prefix = ""
                text = ""
                return
            }
            parameter = header.name
            guard remaining.first == " " else { return nil }
            let next = remaining.drop(while: { $0 == " " })
            if let first = next.first, ["-", "—", "–", "="].contains(first), next.dropFirst().first == " " {
                separator = remaining.startIndex..<next.index(after: next.startIndex)
                marker = next.startIndex
            } else if parameter != nil, next.first?.isLetter == true {
                separator = remaining.startIndex..<remaining.startIndex
                marker = remaining.startIndex
            } else {
                return nil
            }
            let content = remaining[separator.upperBound...].drop(while: { $0 == " " })
            guard content.isNotEmpty else { return nil }
            prefix = String(line[..<content.startIndex])
            text = String(content)
        }

        private static func header(
            for word: Substring, in line: Substring, signature: FunctionSignatureSyntax, parameters: Set<String>
        ) -> (name: String?, remaining: Substring)? {
            let tail = line[word.endIndex...]
            switch word {
            case "Returns":
                guard let result = signature.returnClause?.type,
                      !["Void", "Swift.Void", "()"].contains(result.trimmedDescription) else { return nil }
            case "Throws":
                guard signature.effectSpecifiers?.throwsClause != nil else { return nil }
            case "Parameter":
                guard tail.first == " " else { return nil }
                let name = tail.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                guard parameters.contains(String(name)) else { return nil }
                return (String(name), tail[name.endIndex...])
            case "Parameters":
                guard parameters.isNotEmpty, tail.allSatisfy(\.isWhitespace) else { return nil }
            default: return nil
            }
            return (nil, tail)
        }

        func becomesField(_ before: String, _ after: String) -> Bool {
            if field == "Parameters" {
                return promotesParameters(before, after)
            }
            if let parameter {
                let name = prefix.dropFirst("Parameter ".count) + text
                // The compiler preserves an unescaped malformed name, but escapes plain text in a paragraph.
                guard !name.contains("<") else { return false }
                let original = Self.parameterMarkup(name: String(name), body: "")
                let revised = Self.parameterMarkup(name: parameter, body: Self.escaped(text))
                guard !before.contains("<Name>" + parameter + "</Name>"),
                      let rest = Self.removing(original, from: before),
                      let updated = Self.removing(revised, from: after) else { return false }
                return rest.utf8.elementsEqual(updated.utf8)
            }
            let tag = field == "Returns" ? "ResultDiscussion" : "ThrowsDiscussion"
            guard !before.contains("<" + tag + ">"),
                  let bounds = Self.contents(of: "<" + tag + "><Para>", ending: "</Para></" + tag + ">", in: after)
            else { return false }
            let item = "<Item><Para>" + Self.escaped(prefix) + after[bounds.body] + "</Para></Item>"
            guard let rest = Self.removing(item, from: before) else { return false }
            return Self.sameRemainder(rest, after.replacingCharacters(in: bounds.all, with: ""))
        }

        private func promotesParameters(_ before: String, _ after: String) -> Bool {
            guard let group = Self.contents(of: "<Item><Para>Parameters</Para><List-Bullet>",
                                            ending: "</List-Bullet></Item>", in: before) else { return false }
            var list = before[group.body]
            var updated = after
            var names = Set<String>()
            while list.hasPrefix("<Item><Para>"), let end = list.range(of: "</Para></Item>") {
                let body = list[list.index(list.startIndex, offsetBy: "<Item><Para>".count)..<end.lowerBound]
                guard let colon = body.range(of: ": ") else { return false }
                let name = String(body[..<colon.lowerBound])
                let parameter = Self.parameterMarkup(name: name, body: String(body[colon.upperBound...]))
                guard parameters.contains(name), names.insert(name).inserted,
                      !before.contains("<Name>" + name + "</Name>"),
                      let reduced = Self.removing(parameter, from: updated) else { return false }
                updated = reduced
                list = list[end.upperBound...]
            }
            guard list.isEmpty, names.isNotEmpty else { return false }
            return Self.sameRemainder(before.replacingCharacters(in: group.all, with: ""), updated)
        }

        private static func parameterMarkup(name: String, body: String) -> String {
            "<Parameter><Name>" + name + "</Name><Direction isExplicit=\"0\">in</Direction><Discussion><Para>" +
                body + "</Para></Discussion></Parameter>"
        }

        private static func contents(
            of start: String, ending: String, in markup: String
        ) -> (body: Range<String.Index>, all: Range<String.Index>)? {
            guard let open = markup.range(of: start), !markup[open.upperBound...].contains(start),
                  let end = markup.range(of: ending, range: open.upperBound..<markup.endIndex) else { return nil }
            return (open.upperBound..<end.lowerBound, open.lowerBound..<end.upperBound)
        }

        private static func removing(_ text: String, from markup: String) -> String? {
            guard let match = markup.range(of: text), !markup[match.upperBound...].contains(text) else { return nil }
            return markup.replacingCharacters(in: match, with: "")
        }

        private static func sameRemainder(_ lhs: String, _ rhs: String) -> Bool {
            func cleaned(_ markup: String) -> String {
                ["List-Bullet", "Discussion", "Parameters"].reduce(markup) {
                    $0.replacingOccurrences(of: "<" + $1 + "></" + $1 + ">", with: "")
                }
            }
            return cleaned(lhs).utf8.elementsEqual(cleaned(rhs).utf8)
        }

        private static func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
    }
}
