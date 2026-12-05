import SwiftLintCore

@AutoConfigParser
struct ShippingDebugTrapConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<ShippingDebugTrapRule>(.warning)
    @ConfigurationElement(key: "shipping_modules")
    private(set) var shippingModules = Set<String>()
    @ConfigurationElement(key: "shipping_conditions")
    private(set) var shippingConditions = Set<String>()

    func shippingBuild(_ arguments: [String]) -> String? {
        let arguments = swiftOptions(in: arguments)
        guard let flag = arguments.lastIndex(of: "-module-name"), let module = arguments.dropFirst(flag + 1).first,
              shippingModules.contains(module) else { return nil }
        var defines = Set<String>()
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            if argument == "-D", let name = iterator.next() {
                defines.insert(name)
            } else if argument.hasPrefix("-D") {
                defines.insert(String(argument.dropFirst(2)))
            }
        }
        if !shippingConditions.isEmpty {
            let active = defines.intersection(shippingConditions).sorted()
            return active.isEmpty ? nil : module + " " + active.map { "-D" + $0 }.joined(separator: " ")
        }
        let optimization = arguments.last { ["-Onone", "-O", "-Osize", "-Ounchecked"].contains($0) }
        guard let optimization, optimization != "-Onone", !defines.contains("DEBUG") else { return nil }
        return module + " " + optimization
    }

    private func swiftOptions(in arguments: [String]) -> [String] {
        var swift = [String]()
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "-Xcc", "-Xcxx", "-Xlinker", "-Xllvm", "-Xclang-linker": _ = iterator.next()
            case "-Xfrontend": continue
            default: swift.append(argument)
            }
        }
        return swift
    }
}
