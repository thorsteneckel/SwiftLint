import Foundation
import SwiftSyntax

/// A direct single-endpoint transfer with curl's startup files and proxy environment accounted for.
struct CurlClientTransfer {
    let scheme: String
    let host: String
    let options: Set<String>

    init?(launch: FoundationProcessLaunch, calls: FoundationProcessCalls, clientOptions: Set<String>) {
        guard calls.executablePath(launch) == "/usr/bin/curl", let items = calls.argumentList(launch)
        else { return nil }
        let strings = items.compactMap(calls.string)
        guard strings.count == items.count else { return nil }
        let environment = calls.value(launch.environment)?.as(DictionaryExprSyntax.self)
        let empty = environment?.content.as(TokenSyntax.self)?.tokenKind == .colon
        self.init(arguments: strings, emptyEnvironment: empty, clientOptions: clientOptions)
    }

    init?(arguments: [String], emptyEnvironment: Bool, clientOptions: Set<String>) {
        guard let first = arguments.first, ["-q", "--disable"].contains(first) else { return nil }
        var rest = arguments.dropFirst()
        var direct = emptyEnvironment
        var options = Set<String>()
        var address: String?
        let harmless: Set<String> = ["--silent", "-s", "--show-error", "-S", "--verbose", "-v", "--fail", "-f"]
        while let item = rest.popFirst() {
            if harmless.contains(item) {
                continue
            }
            if clientOptions.contains(item) {
                options.insert(item)
            } else if ["-x", "--proxy", "--noproxy"].contains(item) {
                guard let value = rest.popFirst(), value == (item == "--noproxy" ? "*" : "") else { return nil }
                direct = true
            } else if item == "--url" || item == "--" {
                guard address == nil, let value = rest.popFirst(), !value.hasPrefix("-"), item != "--" || rest.isEmpty
                else { return nil }
                address = value
            } else {
                guard address == nil, !item.hasPrefix("-") else { return nil }
                address = item
            }
        }
        guard direct, let address, !address.contains("{"), !address.contains("}"),
              let url = URLComponents(string: address), let scheme = url.scheme?.lowercased(),
              let raw = url.host, let host = Self.remoteHost(raw) else { return nil }
        self.scheme = scheme
        self.host = host
        self.options = options
    }

    static func hostName(_ raw: String) -> String? {
        var name = raw.lowercased()
        if name.hasSuffix(".") {
            name.removeLast()
        }
        guard !name.isEmpty, name.utf8.count <= 253 else { return nil }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { return nil }
        return name
    }

    static func remoteHost(_ raw: String) -> String? {
        guard let host = hostName(raw), !isLoopback(host) else { return nil }
        return host
    }

    private static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".localhost") {
            return true
        }
        let labels = host.split(separator: ".")
        let numeric = labels.allSatisfy { part in
            if part.hasPrefix("0x") {
                return part.dropFirst(2).allSatisfy(\.isHexDigit)
            }
            return part.utf8.allSatisfy { (48...57).contains($0) }
        }
        guard numeric else { return false }
        let octets = labels.compactMap { part -> UInt8? in
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            return byte
        }
        return octets.count != 4 || octets.first == 127
    }
}
