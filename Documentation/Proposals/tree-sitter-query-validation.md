# Tree-sitter query validation

Status: a separately invoked JSON grammar validator and opt-in `tree_sitter_query_evidence` analyzer are prepared. A macOS integration test passed against the pinned JSON grammar and runtime objects and a real SwiftTreeSitter module.

The operator explicitly builds and runs `tools/TreeSitterEvidenceValidator`, passing the exact UTF-8 query files as arguments and redirecting its JSON output to a project-controlled evidence file. By default it uses the pinned Tree-sitter runtime and JSON grammar. For another native grammar, the operator may explicitly invoke the standalone validator with:

```sh
tree-sitter-evidence-validator --grammar-library /absolute/path/libgrammar.dylib \
  --grammar-symbol tree_sitter_example --grammar-name tree-sitter-example \
  --grammar-revision 0123456789abcdef0123456789abcdef01234567 -- query.scm > evidence.json
```

The library must export the named zero-argument Tree-sitter language factory and be compatible with the pinned runtime ABI. Loading a native library executes code with the validator's privileges. Its source, revision, integrity, factory signature and safe execution are the operator's responsibility. The supplied identity and revision are assertions and are not independently verified. An invalid or malicious library can crash the validator or execute arbitrary code. The resulting evidence records the supplied identity and revision, the observed grammar ABI, exact query bytes, outcome and error byte offset. SwiftLint configuration never supplies a library path or executable. SwiftLint must not launch this validator or load native libraries to consume the evidence. The evidence file is project-controlled input, like SwiftLint's configuration. It is not an independent security attestation. The consumer reads only a regular file of at most 4 MiB, rejects a final symbolic link, and opens nonblocking so a FIFO cannot hang lint.

The validator calls the Tree-sitter C `ts_query_new` API. A `valid` record only establishes that this C query compiled against the pinned grammar. SwiftTreeSitter 0.25 also parses predicates during `Query(language:data:)`, so it may still reject a query accepted by the validator. The validator accepts up to 512 regular query files, each up to 1 MiB and 2 MiB in total. It rejects final symbolic links and opens nonblocking to avoid waiting on a FIFO.

The consumer helper accepts a record only when schema version, exact query bytes, grammar identity, grammar revision, runtime revision and ABI all match the expected values, and the query has exactly one well-formed record. Missing, stale, duplicate, malformed and unsupported records are unverified, never valid. `other_error` is unverified. The analyzer checks the configured Query and Language initializer USRs and a direct, zero-argument grammar factory USR. The operator's configuration explicitly associates that exact factory declaration with the grammar revision. A mutable language variable is not accepted. The analyzer also checks the configured Data initializer USR. A project's configuration is a contract and can be incorrect. The evidence is not an independent attestation of the application's dependency versions.

Tree-sitter reports UTF-8 byte offsets in evaluated query bytes. Swift's source spelling is not generally the same byte sequence: escapes, raw-string delimiters, string interpolation, multiline indentation and Unicode affect the mapping. The analyzer supports single-line normal and raw literals with explicit byte mapping for simple and Unicode escapes. It skips interpolation, multiline literals, and unsupported or malformed escapes. A separate advisory detects repeated simple named-node alternatives only when the entire query is an alternation of named nodes with optional simple captures and without predicates, fields, nested patterns or trailing constructs. Both the node name and capture name must match. It requires valid evidence for the exact query and reports the repeated alternative without rewriting it. All other alternative forms remain unverified.

Before enabling the validator, verify the pinned runtime, the selected grammar and their transitive resolution, compile it in the coordinated build environment, and compare actual compiler output with the evidence helper. Required end-to-end cases include valid captures, unknown node and field, grammar revision mismatch, modified query bytes, duplicate entries, Unicode before an error, raw and escaped literals, multiline strings, dynamic expressions, stale or missing records, and lookalike initializers. Verify exact Swift diagnostic positions and that no native code or helper executable runs during lint. The completed macOS probe covers the validator, SourceKit resolution and diagnostic locations for selected valid, unknown-node, unknown-field and lookalike examples. The validator was linked against prebuilt pinned objects. This does not establish coverage for all dependency versions or every listed case.

The prepared `TreeSitterEvidenceIntegrationTests` runs the validator specified by
`SWIFTLINT_TREE_SITTER_VALIDATOR` and accepts full compiler flags as a JSON string
array in `SWIFTLINT_TREE_SITTER_SWIFTC_ARGS`. It typechecks a real SwiftTreeSitter
fixture before resolving initializer and factory USRs, then compares analyzer
diagnostic locations for valid, unknown-node, unknown-field and lookalike calls.
The test is conditional on both variables. It passed on macOS with the pinned
objects and real SwiftTreeSitter module. Other platforms and versions require
separate verification.

The alternate-library validator was also compiled directly against the pinned runtime and tested with the official tree-sitter-python v0.23.6 grammar at commit `bffb65a8cfe4e46290331dfef0dbf0ef3679de11`. Its ABI was 14. A Python function query compiled, an unknown node produced `node_type`, and an absent factory and invalid revision were rejected. The default JSON grammar continued to accept a valid object query. This validates the standalone path only. An analyzer integration test with the matching application's actual SourceKit factory identity remains open. The supplied revision remains an operator assertion, not a verified library provenance.
