# Return reflection rejects static owning fields

Reflecting a function's result cannot admit a type whose comptime fields own
runtime references. An explicit return annotation cannot bypass this rule.
The rule applies before execution, retaining or releasing.
