# Review of Leaf render branches

Status: the combined real-module `LeafRenderBranchSymbolProbeTests.realLeafRenderPaths` test passed with the pinned LeafKit dependency and SourceKit. It verified two fallback positions and four distinct positions across the three enabled rules. The separate syntax and generated-example suites also passed (four tests across two suites).

LeafKit's `UnsafeUnescapedLeafTag` inherits `LeafTag`. Its `render(_:)` takes `LeafContext` and returns `LeafData`. Match protocol identity and relevant Leaf API declarations with SourceKit against the actual pinned dependency. Textual names, lookalike protocols and template-only `#unsafeHTML` are insufficient. The optional `LeafRenderBranchSymbolProbeTests` fixture accepts `SWIFTLINT_LEAFKIT_SWIFTC_ARGS` as a JSON array of compiler flags pointing to prebuilt real LeafKit and its transitive modules. It checks API identity and runs the analyzer using the USRs observed from that real compiler context.

The narrow implementation follows a proven immutable local binding directly extracted from the render context to a `LeafData.string` return in the same render function, and reports the specific unchecked return when a mutable Boolean leaves a potential fallback path. A default value of true does not prove that the configured application ever sets it to false, and registration and deployed reachability remain project assertions. Branches returning constants should not be reported. A configured encoder must be identified by its resolved declaration and by an explicit project contract for HTML text. Spelling, a helper name, and an HTML-text encoder used in an attribute or script context are not proof. It currently recognizes a guard binding, a single conditional encoder return, and a direct fallback return. Other early returns, aliases, conditional compilation, missing compiler information and interprocedural flows remain unverified. Do not equate lack of a finding with safe output. The probe's configured encoder replaces ampersands and angle brackets for HTML text. The declaration USR and output context remain explicit project contracts.

Issues #708, #715 and #717 describe overlapping views of one unsafe path. A shared analysis should represent each unsafe output by its declaration USR and source range, and produce one finding at the most specific unchecked fragment or return. A registration diagnostic is appropriate only where no more precise output location is available. The planned #708 identifier is `unsafe_leaf_tag_default`. The #715 identifier is `unsafe_leaf_fragment` and its current direct fragment pattern is structurally distinct. Until all three analyses share or reconcile findings, cross-rule deduplication cannot be claimed.

The real-module fixture covers a raw fallback after an encoded branch, a direct raw helper, a safe encoded helper, an unreachable literal-false branch, fixed output and an immutable flag. The combined run checks exact diagnostic positions for the supported, structurally distinct forms with all three rules enabled. Other early returns, indirect helpers, unrelated API lookalikes, insertion contexts and overlapping findings require further verification. The fixture does not establish general cross-rule deduplication.

The prepared direct-helper path requires a local one-parameter function whose
only statement returns `.string` of that parameter. SourceKit must resolve its
declaration and call to the same USR and resolve the LeafKit factory. Literal
`if false` branches without `else` are skipped. A preceding unconditional return
or an indirect helper is not followed. The passed real-module fixture includes these
shapes and a safe encoded helper. Its combined configuration enables the three
rules for the same set of tags, while general cross-rule deduplication remains
unresolved.
