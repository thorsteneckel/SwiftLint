import SwiftLintCore

@AcceptableByConfigurationElement
enum CommentProseLanguage: String {
    case english = "en"
    case german = "de"
}

@AutoConfigParser
struct ProseSentenceConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "language")
    private(set) var language = CommentProseLanguage.english
    @ConfigurationElement(key: "allowed_starts")
    private(set) var allowedStarts = Set<String>()

    func hasLowercaseStart(_ text: String) -> Bool {
        guard let last = text.last, ".!?".contains(last) else { return false }
        let sentence = text.dropLast()
        let words = sentence.split(separator: " ")
        guard words.count >= 3, let first = words.first, first.startIndex == sentence.startIndex,
              !allowedStarts.contains(String(first)), sentence.allSatisfy({
                  $0.isLetter || $0.isNumber || " ,’'-".contains($0)
              }) else { return false }
        switch language {
        case .english:
            return [
                "a",
                "an",
                "the",
                "this",
                "these",
                "that",
                "those",
                "it",
                "we",
                "you",
                "if",
                "when",
                "returns",
                "creates",
                "reads",
                "writes",
                "loads",
                "saves",
                "computes",
                "removes",
                "provides",
            ].contains(first)
        case .german:
            return [
                "der",
                "die",
                "das",
                "den",
                "dem",
                "ein",
                "eine",
                "einen",
                "dieser",
                "diese",
                "dieses",
                "wir",
                "wenn",
                "falls",
                "gibt",
                "liest",
                "schreibt",
                "lädt",
                "liefert",
                "erzeugt",
                "speichert",
            ].contains(first)
        }
    }
}
