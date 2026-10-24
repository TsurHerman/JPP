# base_import

Every module authors the imports it needs. The Base folder supplies wrapping
same-type integer arithmetic, float64 arithmetic, floating `/`, and truncating integer
`div`; the compiler gives those words no bodies.

Three fresh contexts compare ordinary Base arithmetic, a caller override
placed before Base, and Base placed before the override. Import position
and caller-first accumulation determine which methods win. An inherited
Base entry also precedes a deeper library's own imports. Base has no special
fallback tier. The overriding provider performs the same wrapping integer addition
and counts its calls: three in the customized context and none when Base leads.
Selection is observable without changing the mathematical answer.

The audited provider uses the same integer qualifier as Base, so these calls
compare import position at equal specificity.
