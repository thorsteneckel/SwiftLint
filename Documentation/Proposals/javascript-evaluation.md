# JavaScript evaluation review

`web_view_script_url` (#459) checks script schemes used for WebKit navigation;
it deliberately does not cover APIs that execute JavaScript bodies. The
WebKit completion error check (#591) covers a returned error being treated as
a successful value. Neither establishes where an evaluated body came from.

The opt-in `dynamic_javascript_evaluation` analyzer reviews a direct script
body derived from configured source-parameter USRs. It resolves the JavaScriptCore
or WebKit sink and offers no automatic correction. Fixed literals and data
passed separately as named arguments are distinct from an interpolated script
body. An approved bundle resource can be left outside the configured external
sources, but the analyzer does not establish that the resource or its bundle
is trustworthy. Unknown provenance requires human review; silence is not a
proof of safety. Test fixtures also need project-specific review.

The analyzer fixture includes a bundle-loading expression whose resulting local
variable is outside the configured parameter flow. That case is skipped for
the same reason regardless of the bundle URL or resource bytes. A separate
temporary-bundle test exercises actual resource lookup, a missing name, a
foreign bundle, changed bytes and deletion after lookup. Those filesystem
observations do not establish that the analyzer checked any of those properties.

For fixed WebKit function bodies, `callAsyncJavaScript` accepts a separate
arguments dictionary and a content world. This is a possible design where the
deployment target supports the API (macOS 11 or iOS 14 and later according to
the SDK declaration) and the chosen content world and frame are appropriate.
It is not a mechanical rewrite: the function body, return behavior, availability,
and isolation semantics must be checked for the application.
