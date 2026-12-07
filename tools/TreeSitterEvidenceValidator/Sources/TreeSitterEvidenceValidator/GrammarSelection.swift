import Foundation
import TreeSitter
import TreeSitterJSON
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Loading native code is an explicit operator action in this standalone executable.
struct GrammarArguments {
    struct External {
        let library: String
        let symbol: String
        let name: String
        let revision: String
    }

    let external: External?
    let queries: [String]

    static func parse(_ arguments: [String]) throws -> GrammarArguments {
        guard arguments.first == "--grammar-library" else {
            guard !arguments.isEmpty, !arguments.contains(where: { $0.hasPrefix("--grammar-") }) else {
                throw ValidatorError.invalidInput
            }
            return GrammarArguments(external: nil, queries: arguments)
        }
        guard arguments.count >= 9, arguments[2] == "--grammar-symbol", arguments[4] == "--grammar-name",
              arguments[6] == "--grammar-revision", arguments[8] == "--" else { throw ValidatorError.invalidInput }
        let library = arguments[1], symbol = arguments[3], name = arguments[5], revision = arguments[7]
        let identifier = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        let first = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_")
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        guard library.hasPrefix("/"), !symbol.isEmpty, symbol.unicodeScalars.allSatisfy(identifier.contains),
              symbol.unicodeScalars.first.map(first.contains) == true,
              !name.isEmpty, name.utf8.count <= 128,
              name.unicodeScalars.allSatisfy({ identifier.contains($0) || $0 == "-" || $0 == "." }),
              revision.utf8.count == 40, revision.unicodeScalars.allSatisfy(hex.contains),
              arguments.count > 9 else { throw ValidatorError.invalidInput }
        return GrammarArguments(external: External(library: library, symbol: symbol, name: name, revision: revision),
                                queries: Array(arguments.dropFirst(9)))
    }
}

final class LoadedGrammar {
    let language: OpaquePointer
    let name: String
    let revision: String
    private let handle: UnsafeMutableRawPointer?

    init(_ arguments: GrammarArguments.External?) throws {
        guard let arguments else {
            guard let language = tree_sitter_json() else { throw ValidatorError.incompatibleGrammar }
            self.language = language
            self.name = "tree-sitter-json"
            self.revision = "ee35a6ebefcef0c5c416c0d1ccec7370cfca5a24"
            self.handle = nil
            return
        }
        #if canImport(Darwin) || canImport(Glibc)
        guard let handle = dlopen(arguments.library, RTLD_NOW | RTLD_LOCAL) else { throw ValidatorError.invalidInput }
        guard let address = dlsym(handle, arguments.symbol) else {
            dlclose(handle)
            throw ValidatorError.invalidInput
        }
        typealias Factory = @convention(c) () -> OpaquePointer?
        let factory = unsafeBitCast(address, to: Factory.self)
        guard let language = factory() else {
            dlclose(handle)
            throw ValidatorError.incompatibleGrammar
        }
        self.language = language
        self.name = arguments.name
        self.revision = arguments.revision
        self.handle = handle
        #else
        throw ValidatorError.invalidInput
        #endif
    }

    deinit {
        #if canImport(Darwin) || canImport(Glibc)
        if let handle { dlclose(handle) }
        #endif
    }
}
