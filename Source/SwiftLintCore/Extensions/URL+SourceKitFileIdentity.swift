import Foundation

public extension URL {
    /// Whether a SourceKit-reported path names this file, allowing symbolic-link aliases.
    /// Unresolvable paths match only when their original path strings are identical.
    func matchesSourceKitFilePath(_ sourceKitPath: String?) -> Bool {
        guard let sourceKitPath else { return false }
        let requestedPath = filepath
        if sourceKitPath == requestedPath {
            return true
        }
        guard FileManager.default.fileExists(atPath: requestedPath),
              FileManager.default.fileExists(atPath: sourceKitPath) else { return false }
        // NSString also normalizes the macOS /var and /private/var aliases.
        // swiftlint:disable:next legacy_objc_type
        let requested = (requestedPath as NSString).resolvingSymlinksInPath
        // swiftlint:disable:next legacy_objc_type
        let resolvedSourceKitPath = (sourceKitPath as NSString).resolvingSymlinksInPath
        return requested == resolvedSourceKitPath
    }
}
