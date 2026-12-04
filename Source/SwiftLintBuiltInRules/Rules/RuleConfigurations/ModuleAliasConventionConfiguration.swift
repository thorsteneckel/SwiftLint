import SwiftLintCore

@AutoConfigParser
struct ModuleAliasConventionConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "module_aliases")
    private(set) var moduleAliases = [PackageModuleAliasSpelling]()
}

struct PackageModuleAliasSpelling: Equatable, Sendable, AcceptableByConfigurationElement {
    let package: String
    let product: String
    let module: String
    let allowedNames: Set<String>

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let row = value as? [String: Any], Set(row.keys) == ["package", "product", "module", "allowed_names"],
              let package = row["package"] as? String, !package.isEmpty,
              let product = row["product"] as? String, !product.isEmpty,
              let module = row["module"] as? String, !module.isEmpty,
              let names = row["allowed_names"] as? [String], !names.isEmpty,
              names.allSatisfy({ !$0.isEmpty }) else { throw .invalidConfiguration(ruleID: ruleID) }
        self.package = package
        self.product = product
        self.module = module
        allowedNames = Set(names)
    }

    func asOption() -> OptionType {
        .nest {
            "package" => .string(package)
            "product" => .string(product)
            "module" => .string(module)
            "allowed_names" => allowedNames.asOption()
        }
    }
}
