# Prefix brackets are not construction

Postfix `a[i]` is ratified as the ordinary call `[](a, i)`. A bracket that
starts an expression would be array construction, whose element-type policy
and representation remain OPEN. It is rejected by the frontend rather than
given a provisional meaning; the same applies to a bare `[]` value, which
`bindword([])` spells without claiming the empty literal.
