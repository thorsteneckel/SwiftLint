import Foundation

/// Extracts type-checking options from SwiftPM's verbose manifest compilation command.
enum PackageManifestCompilerArguments {
    static func parse(_ line: String) -> [String]? {
        guard line.contains(" -package-description-version "),
              let start = line.range(of: " -frontend -c "),
              line[..<start.lowerBound].hasSuffix("/swift-frontend") ||
                line[..<start.lowerBound].hasSuffix("/swift-frontend'") else { return nil }
        // SwiftPM quotes paths with spaces using shell syntax. Tokenize the printed command without executing it.
        guard let arguments = words(line[start.upperBound...]), let primary = arguments.firstIndex(of: "-primary-file"),
              let source = arguments.dropFirst(primary + 1).first else { return nil }
        let name = URL(filePath: source).lastPathComponent
        guard name == "Package.swift" || name.wholeMatch(of: #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#) != nil
        else { return nil }
        let paired: Set<String> = [
            "-D",
            "-F",
            "-I",
            "-Xcc",
            "-enable-experimental-feature",
            "-enable-upcoming-feature",
            "-module-name",
            "-package-description-version",
            "-resource-dir",
            "-sdk",
            "-swift-version",
            "-target",
        ]
        var result = [source]
        var iterator = arguments.makeIterator()
        while let option = iterator.next() {
            if paired.contains(option) {
                guard let value = iterator.next() else { return nil }
                result.append(contentsOf: [option, value])
            } else if ["-D", "-F", "-I"].contains(where: { option.hasPrefix($0) && option.count > 2 }) {
                result.append(option)
            }
        }
        return result
    }

    private static func words(_ input: Substring) -> [String]? {
        var words = [String]()
        var word = ""
        var quote: Character?
        var escaped = false
        var started = false
        for char in input {
            if escaped {
                word.append(char)
                escaped = false
            } else if char == "\\", quote != "'" {
                escaped = true
            } else if let delimiter = quote {
                if char == delimiter {
                    quote = nil
                } else {
                    word.append(char)
                }
            } else if char == "'" || char == "\"" {
                quote = char
            } else if char.isWhitespace {
                if started {
                    words.append(word)
                }
                word = ""
                started = false
                continue
            } else {
                word.append(char)
            }
            started = true
        }
        guard !escaped, quote == nil else { return nil }
        if started {
            words.append(word)
        }
        return words
    }
}
