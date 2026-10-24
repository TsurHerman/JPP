# Static type facts

`Base.Reflection` exposes native type kinds, exact type identity, error-union
success/error components, finite error-set facts, and an ordinary error-set
predicate. `typeKind`, `typeEquality`, and `finiteErrorSet` return explicit static
fact types; their `.Value` survives pack construction and can select source
methods returning types. Ordinary boolean literals remain runtime data.

Component queries preserve native type identity and unwrap only the requested
error-union layer. Open error sets remain distinguishable from finite ones.
The existing `returnType` query composes with these facts, including an exact
error-valued element, without executing an initializer or source callback.
