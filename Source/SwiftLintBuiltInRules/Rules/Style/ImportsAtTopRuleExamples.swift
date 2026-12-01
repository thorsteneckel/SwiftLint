import SwiftLintCore

internal struct ImportsAtTopRuleExamples {
    static let nonTriggeringExamples = #examples([
        "import Foundation\nstruct Thing {}",
        "// Header\n@testable import Foundation\npublic import Swift\nstruct Thing {}",
        "import struct Foundation.Date\nfunc work() {}",
        "#warning(\"notice\")\nimport Foundation",
        "#error(\"stop\")\nimport Foundation".asExample(excludeFromDocumentation: true),
        "#sourceLocation(file: \"generated.swift\", line: 42)\nimport Foundation\n#sourceLocation()",
        "struct Thing {\n    import Foundation\n}".asExample(excludeFromDocumentation: true),
        "#if os(macOS)\nstruct Thing {}\n#endif\n#if os(iOS)\nimport Swift\n#endif",
        "#if arch(arm64)\nstruct Thing {}\n#endif\n#if arch(x86_64)\nimport Swift\n#endif",
        "#if os(macOS) && os(iOS)\nstruct Thing {}\n#endif\nimport Swift",
        "#if swift(>=5.9)\nstruct Thing {}\n#endif\n#if swift(<5.9)\nimport Swift\n#endif",
        "#if swift(>=5.10)\nstruct Thing {}\n#endif\n#if swift(<05.010.000)\nimport Swift\n#endif",
        "#if compiler(>=6.0.2)\nstruct Thing {}\n#endif\n#if compiler(<6.0.2)\nimport Swift\n#endif",
        "#if !swift(>=6) && !swift(<6)\nstruct Thing {}\n#endif\nimport Swift",
        "import\nimport Foundation".asExample(excludeFromDocumentation: true),
        """
        #if DEBUG
        import Foundation
        #else
        import Swift
        #endif
        struct Thing {}
        """,
        """
        #if DEBUG
        struct Thing {}
        #else
        import Foundation
        #endif
        """,
        """
        #if DEBUG
        #if os(macOS)
        struct Thing {}
        #else
        import Foundation
        #endif
        #else
        import Swift
        #endif
        """,
        """
        #if DEBUG
        struct Thing {}
        #endif
        #if !DEBUG
        import Foundation
        #endif
        """,
        """
        #if DEBUG
        struct Thing {}
        #elseif OTHER
        import Foundation
        #endif
        """,
        """
        #if os(macOS) && canImport(Foundation)
        struct Thing {}
        #endif
        #if !os(macOS) || !canImport(Foundation)
        import Foundation
        #endif
        """,
    ])

    static let triggeringExamples = #examples([
        "struct Thing {}\n↓import Foundation",
        "#file\n↓import Swift",
        "#line\n↓import Swift",
        "#someMacro()\n↓import Foundation".asExample(excludeFromDocumentation: true),
        "#if swift(>=5.9) && swift(<5.10)\nstruct Thing {}\n#endif\n↓import Swift",
        "#if swift(>=6) && compiler(<6)\nstruct Thing {}\n#endif\n↓import Swift",
        "#if os(macOS)\nstruct Thing {}\n#endif\n#if os(macOS)\n↓import Swift\n#endif",
        "#if os(macOS)\nstruct Thing {}\n#endif\n#if arch(arm64)\n↓import Swift\n#endif",
        "#if os(macOS)\nstruct Thing {}\n#endif\n#if os(FutureOS)\n↓import Swift\n#endif",
        "func work() {}\n@testable ↓import Foundation",
        "let value = 1\n↓import struct Foundation.Date",
        "struct Thing {}\n↓import Foundation\n↓import Swift",
        """
        #if DEBUG
        struct Thing {}
        ↓import Foundation
        #else
        import Swift
        #endif
        """,
        """
        struct Thing {}
        #if DEBUG
        ↓import Foundation
        #elseif os(macOS)
        ↓import Swift
        #else
        ↓import Dispatch
        #endif
        """,
        """
        #if DEBUG
        struct DebugThing {}
        #else
        func releaseWork() {}
        #endif
        ↓import Foundation
        """,
        """
        #if DEBUG
        #if os(macOS)
        struct MacThing {}
        #else
        struct OtherThing {}
        #endif
        ↓import Foundation
        #else
        import Swift
        #endif
        """,
        """
        #if DEBUG
        import Foundation
        #else
        struct ReleaseThing {}
        ↓import Swift
        #endif
        """,
        """
        #if DEBUG
        struct Thing {}
        #endif
        ↓import Foundation
        """,
        """
        #if DEBUG
        struct Thing {}
        #elseif OTHER
        import Foundation
        #endif
        #if OTHER
        ↓import Swift
        #endif
        """,
        """
        #if DEBUG
        #if os(macOS)
        struct Thing {}
        #endif
        #endif
        #if DEBUG && os(macOS)
        ↓import Foundation
        #endif
        """,
    ])
}
