# A handler must return one expression handle

The handler returns an ordinary integer value rather than an expression
constructed with `syntaxInteger`. Expansion rejects this result instead of
implicitly converting runtime data into source syntax.
