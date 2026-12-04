# A caller chooses what an index means

Two programs index the same storage with the same source text:

| Program | Leading provider | Direct `shelf(10, 20, 30)[2]` | Library `pick(...)` |
|---|---|---|---|
| `plain.jpp` | `zero_based` | 30 | 30 |
| `shadowed.jpp` | `one_based` | 20 | 20 |

`s[2]` is the ordinary call `[](s, 2)`. Both providers define the same
signature, so context position selects between them, exactly as for any other
word. `lib.jpp` declares `export pick, []`: its `pick(s) = s[2]` has a lexical
declaration for `[]` and no implementation of its own. The caller supplies one
and keeps priority inside the library.

The runtime has no privileged array operation and no index-base setting. The
storage module exports no `[]` at all; a convention exists only where a
provider authors it.
