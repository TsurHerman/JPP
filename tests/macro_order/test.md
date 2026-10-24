# Macro execution uses the ordinary ordered dispatcher

Both `First` and `Second` accept the native `Expr` handle type. The macro
provider authors the direct edge `First <: Second`, so its first method wins;
without that edge, its competing same-module methods are ambiguous.

The handler calls an imported helper, which calls `selectValue`. The provider's
context must remain first through that call: its result is 11, while the helper's
own ordered implementation would produce 90. This checks ordinary accumulated
context, predicate applicability, authored order and module priority inside the
compiled expansion host. There is no separate macro matcher.
