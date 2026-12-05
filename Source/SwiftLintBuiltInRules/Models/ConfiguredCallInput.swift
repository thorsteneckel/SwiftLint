/// A one-based input position and compiler declaration identifier in a project rule configuration.
struct ConfiguredCallInput {
    let usr: String
    let position: Int

    init?(_ text: String) {
        let parts = text.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].utf8.allSatisfy({ (48...57).contains($0) }),
              let position = Int(parts[0]), position > 0 else { return nil }
        let usr = String(parts[1])
        guard usr.hasPrefix("s:") || usr.hasPrefix("c:"), usr.count > 2, !usr.contains(where: \.isWhitespace)
        else { return nil }
        self.usr = usr
        self.position = position
    }
}
