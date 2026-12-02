import Foundation
import SourceKittenFramework
import SwiftSyntax

/// A specific location within a source file.
public struct Location: CustomStringConvertible, Comparable, Codable, Sendable {
    /// The file path on disk for this location.
    public let file: URL?
    /// The line offset in the file for this location. 1-indexed.
    public let line: Int?
    /// The character offset in the file for this location. 1-indexed.
    public let character: Int?

    /// A lossless printable description of this location.
    public var description: String {
        // Xcode likes warnings and errors in the following format:
        // {full_path_to_file}{:line}{:character}: {error,warning}: {content}
        let fileString = file?.path ?? "<nopath>"
        let lineString = ":\(line ?? 1)"
        let charString = ":\(character ?? 1)"
        return [fileString, lineString, charString].joined()
    }

    /// Creates a `Location` by specifying its properties directly.
    ///
    /// - parameter file:      The file path on disk for this location.
    /// - parameter line:      The line offset in the file for this location. 1-indexed.
    /// - parameter character: The character offset in the file for this location. 1-indexed.
    public init(file: URL?, line: Int? = nil, character: Int? = nil) {
        self.file = file
        self.line = line
        self.character = character
    }

    /// Creates a `Location` based on a `SwiftLintFile` and a byte-offset into the file.
    /// Fails if the specified offset was not a valid location in the file.
    ///
    /// - parameter file:   The file for this location.
    /// - parameter offset: The offset in bytes into the file for this location.
    public init(file: SwiftLintFile, byteOffset offset: ByteCount) {
        let view = file.stringView
        let original = view.lineAndCharacter(forByteOffset: offset)
        let lineAndCharacter: (line: Int, character: Int)?
        if original != nil {
            let map = file.physicalLineMap(for: view)
            lineAndCharacter = map.hasCRLF
                ? map.location(forUTF16Offset: view.location(fromByteOffset: offset)) : original
        } else {
            lineAndCharacter = original
        }
        self.init(
            file: file.path,
            line: lineAndCharacter?.line,
            character: lineAndCharacter?.character
        )
    }

    /// Creates a `Location` based on a `SwiftLintFile` and a SwiftSyntax `AbsolutePosition` into the file.
    /// Fails if the specified offset was not a valid location in the file.
    ///
    /// - parameter file:     The file for this location.
    /// - parameter position: The absolute position returned from SwiftSyntax.
    public init(file: SwiftLintFile, position: AbsolutePosition) {
        self.init(file: file, byteOffset: ByteCount(position.utf8Offset))
    }

    /// Creates a `Location` based on a `SwiftLintFile` and a UTF-16 code-unit offset into the file.
    /// Fails if the specified offset was not a valid location in the file.
    ///
    /// - parameter file:   The file for this location.
    /// - parameter offset: The offset in UTF-16 code units into the file for this location.
    public init(file: SwiftLintFile, characterOffset offset: Int) {
        let view = file.stringView
        let original = view.lineAndCharacter(forCharacterOffset: offset)
        let lineAndCharacter: (line: Int, character: Int)?
        if original != nil {
            let map = file.physicalLineMap(for: view)
            lineAndCharacter = map.hasCRLF ? map.location(forUTF16Offset: offset) : original
        } else {
            lineAndCharacter = original
        }
        self.init(
            file: file.path,
            line: lineAndCharacter?.line,
            character: lineAndCharacter?.character
        )
    }

    // MARK: Comparable

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.file != rhs.file {
            return lhs.file?.path < rhs.file?.path
        }
        if lhs.line != rhs.line {
            return lhs.line < rhs.line
        }
        return lhs.character < rhs.character
    }
}

/// Physical UTF-16 line starts for files containing CRLF. CRLF counts as one line break.
struct PhysicalLineMap: Sendable {
    let hasCRLF: Bool
    private let starts: [Int]

    init(_ contents: String) {
        var previousWasCR = false
        var containsCRLF = false
        for byte in contents.utf8 {
            if previousWasCR, byte == 10 {
                containsCRLF = true
                break
            }
            previousWasCR = byte == 13
        }
        hasCRLF = containsCRLF
        guard containsCRLF else {
            starts = []
            return
        }

        var lineStarts = [0]
        var offset = 0
        var pendingCR = false
        for unit in contents.utf16 {
            if pendingCR {
                if unit == 10 {
                    offset += 1
                    lineStarts.append(offset)
                    pendingCR = false
                    continue
                }
                lineStarts.append(offset)
                pendingCR = false
            }
            offset += 1
            if unit == 13 {
                pendingCR = true
            } else if unit == 10 {
                lineStarts.append(offset)
            }
        }
        if pendingCR {
            lineStarts.append(offset)
        }
        starts = lineStarts
    }

    func location(forUTF16Offset offset: Int) -> (line: Int, character: Int)? {
        guard hasCRLF, offset >= 0 else { return nil }
        var lower = 0
        var upper = starts.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if starts[middle] <= offset {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > 0 else { return nil }
        let index = lower - 1
        return (line: index + 1, character: offset - starts[index] + 1)
    }
}

private extension Optional where Wrapped: Comparable {
    static func < (lhs: Optional, rhs: Optional) -> Bool {
        switch (lhs, rhs) {
        case let (lhs?, rhs?):
            return lhs < rhs
        case (nil, _?):
            return true
        default:
            return false
        }
    }
}
