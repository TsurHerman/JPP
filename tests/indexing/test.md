# Indexing is a word

Postfix `a[i, j]` is spelling for the ordinary call `[](a, i, j)`. The word is
`[]` itself: modules define it with `[](receiver, indices...) = ...`, export it
with `export []`, and callers select among its methods by ordinary dispatch.

| Source | Meaning |
|---|---|
| `xs[1]` | `[](xs, 1)`, answered by `Base.FixedArray` for its storage |
| `g[row, column]` | one call with two indices; `grid.jpp` chooses row-major |
| `g[position...]` | a positional splat of a statically shaped pack |
| `g[]` | `[](g)`, here the grid's cell count |
| `menu()[int64](21)` | a type-valued index selecting a callable, then applied |
| `filled(3)[2]` | `Base.Memory` delegating to its checked `read` |

An effect trace proves the receiver and then each index evaluate once, in
written order. Indexing binds tighter than every infix word, chains left to
right, and composes with member access on either side. `bindword([])` passes
the word as a callable value, and the explicit call `[](xs, 2)` is the same
dispatch.

Three providers coexist in one context because each method names its own
receiver: FixedArray storage, Memory buffers, a grid record and a unit `Menu`.
None is privileged and no method is a fallback for another's values.

Related promises: [indexing_context](../indexing_context/test.md) lets a caller
replace the convention; `indexing_undeclared` and `indexing_missing` show that
syntax supplies neither a declaration nor a method; `indexing_prefix`,
`indexing_named`, `indexing_do` and `indexing_unclosed` are frontend rejections.
Array construction such as `[x, y]`, named index sections and indexed
assignment remain undecided.
