# Macros receive syntax and return syntax

Direct `@name(params) = body` definitions receive unevaluated expression handles
and execute through the ordinary source dispatcher.
Identity returns an existing handle; choosing the first argument drops a
second argument's effect. That argument contains a known macro whose handler
would return an invalid result: expansion must discard the argument before
expanding the inner invocation. Other handlers construct a call, pack, string and
Boolean literal. A call-site capture selects the caller's `twice` word.

Ordinary exact-case dispatch on `syntaxKind` distinguishes integer, name and
call syntax before their values exist; an ordinary typed fallback covers all
remaining enum arms. Inspecting or discarding syntax never
executes it. Arguments that survive expansion execute once in their written
order when the resulting runtime program runs.
