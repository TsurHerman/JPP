# Four predicates form a dispatch diamond

The predicates describe numeric types, small numeric types, signed integers,
and small signed integers. The authored order is a diamond:

```text
         Numeric
         /     \
      Small   Signed
         \     /
        SmallSigned
```

Every int16 satisfies all four predicates. Each predicate has its own `kind`
method, and the four authored edges leave SmallSigned as the sole winner.
Other inputs demonstrate the two incomparable middle rules and the fallback:

| Input type | Winning rule | Result |
|---|---|---|
| int16 | SmallSigned | "small signed" |
| int64 | Signed | "signed" |
| uint16 | Small | "small" |
| float64 | Numeric | "numeric" |
| string | Any | "other" |

The result names the selected classification. Base supplies the ordinary order
placing the four domain predicates ahead of Any.

There is deliberately no direct `SmallSigned <: Numeric` edge. This succeeds
because the middle methods eliminate Numeric before losing to SmallSigned.
No transitive edge is inferred. [lattice_gap](../lattice_gap/test.md) shows what
happens when an intermediate predicate has no method at the call.
