# Two definitions, a whole vocabulary

`version.jpp` teaches the language two facts about its values: `<` and `==`.
It defines nothing else. The remaining words are compositions that already
exist in other modules:

| Word | Where it lives | How it is built |
|---|---|---|
| `a > b` | `Base.Comparison` | `b < a` |
| `a <= b` | `Base.Comparison` | `a < b \|\| a == b` |
| `a >= b` | `Base.Comparison` | `b <= a` |
| `a \|\| b`, `a && b` | `Base.Boolean` | the left input selects a method |
| `isOneOf(x, ...)` | `Base.Equality` | `==` over a shrinking pack |
| `check(name, got, want)` | `Base.Test` | `got == want`, then the outcome selects a report |
| `latest(a, b)` | `releases.jpp` | `a > b` selects which input to return |
| `len`, `tail` | `Base.Tuple` | methods over a splatted, shrinking pack |

None of these names `Version`. Each calls ordinary words, and dispatch finds
the provider's two methods through the caller's context.

Two programs make the same calls:

| Program | Leading `<` | `old < new` | `old > new` | `latest(old, new)` |
|---|---|---|---|---|
| `plain.jpp` | `version` | true | false | `new` |
| `reversed.jpp` | `newest_first` | false | true | `old` |

`newest_first.jpp` replaces one method with the same signature. Position
decides, and the replacement reaches `>`, `<=`, `>=` and the `releases`
library without any of them being redefined. Equality is a separate word and
is unaffected.

The scalar leaves remain native: one `<` per numeric domain, and one `==`.
`Base.Comparison` no longer has a native `>`, `Base.Boolean` has no native
code, and `Base.Test` keeps only its printing.
