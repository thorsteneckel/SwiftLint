import SwiftLintCore
import SwiftSyntax

/// Recognizes construction of a persistent tree by a file-local, final XMLParser delegate.
struct XMLEventTreeBuilder {
    let trace: XMLParserTrace
    let treeWriters: Set<String>

    func buildsTree(_ methods: [FunctionDeclSyntax]) -> Bool {
        guard !methods.contains(where: customizesReader) else { return false }
        let selector = "parser:didStartElement:namespaceURI:qualifiedName:attributes:"
        return methods.contains { method in
            guard method.name.text == "parser",
                  XMLDelegateDefinitions.implements(method, selector: selector, trace: trace),
                  let owner = method.parent?.parent?.parent?.parent?.as(ClassDeclSyntax.self), isClosed(owner),
                  let parameter = method.signature.parameterClause.parameters.dropFirst().first,
                  let name = XMLDelegateDefinitions.usr(parameter.secondName ?? parameter.firstName, trace: trace),
                  let body = method.body else { return false }
            return body.statements.contains { item in
                guard let call = item.item.as(FunctionCallExprSyntax.self) else { return false }
                return appendsElement(call, name: name, owner: owner)
            }
        }
    }

    private func isClosed(_ owner: ClassDeclSyntax) -> Bool {
        guard owner.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }),
              let superclass = owner.inheritanceClause?.inheritedTypes.first?.type.lastToken(viewMode: .sourceAccurate)
        else { return false }
        return XMLDelegateDefinitions.usr(superclass, trace: trace) == "c:objc(cs)NSObject"
    }

    private func customizesReader(_ method: FunctionDeclSyntax) -> Bool {
        guard method.name.text.hasPrefix("parser") else { return false }
        let resolver = "parser:resolveExternalEntityName:systemID:"
        if XMLDelegateDefinitions.implements(method, selector: resolver, trace: trace) {
            return true
        }
        guard let first = method.signature.parameterClause.parameters.first,
              let name = (first.secondName ?? first.firstName).identifier?.name else { return false }
        return method.body?.tokens(viewMode: .sourceAccurate).contains { $0.text == name } == true
    }

    private func appendsElement(_ call: FunctionCallExprSyntax, name: String, owner: ClassDeclSyntax) -> Bool {
        guard let token = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              let usr = XMLDelegateDefinitions.usr(token, trace: trace) else { return false }
        if treeWriters.contains(usr) {
            return call.arguments.contains { parameter($0.expression, matches: name) }
        }
        guard usr == "c:objc(cs)NSXMLElement(im)addChild:", let item = call.arguments.onlyElement,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base?.lastToken(viewMode: .sourceAccurate),
              storedRoot(base, in: owner) else { return false }
        var seen = Set<Int>()
        guard let element = trace.origins.constants.value(of: item.expression, in: trace.path,
                                                          arguments: trace.arguments, visited: &seen),
              let make = element.as(FunctionCallExprSyntax.self), let first = make.arguments.first,
              let label = first.label, let initializer = XMLDelegateDefinitions.usr(label, trace: trace),
              Self.elementInitializers.contains(initializer)
        else { return false }
        return parameter(first.expression, matches: name)
    }

    private func storedRoot(_ token: TokenSyntax, in owner: ClassDeclSyntax) -> Bool {
        guard let usr = XMLDelegateDefinitions.usr(token, trace: trace) else { return false }
        return owner.memberBlock.members.contains { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.bindingSpecifier.tokenKind == .keyword(.let) else { return false }
            return variable.bindings.contains { binding in
                guard binding.accessorBlock == nil, let property = binding.pattern.as(IdentifierPatternSyntax.self),
                      property.identifier.text == token.text else { return false }
                return XMLDelegateDefinitions.usr(property.identifier, trace: trace) == usr
            }
        }
    }

    private static let elementInitializers = [
        "c:objc(cs)NSXMLElement(im)initWithName:",
        "c:objc(cs)NSXMLElement(im)initWithName:URI:",
    ]

    private func parameter(_ expression: ExprSyntax, matches expected: String) -> Bool {
        guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
        return XMLDelegateDefinitions.usr(name, trace: trace) == expected
    }
}
