/// The standard Swift compiler target triple, with the host target as its default.
enum AppleCompilerTarget {
    static func matches(_ arguments: [String]) -> Bool {
        if let index = arguments.lastIndex(of: "-target") {
            guard index + 1 < arguments.count else { return false }
            return arguments[index + 1].split(separator: "-").dropFirst().first == "apple"
        }
        #if canImport(Darwin)
        return true
        #else
        return false
        #endif
    }
}
