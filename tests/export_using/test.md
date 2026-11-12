# Import and re-export a public interface

`export using module` imports the module at that position and exports all names
in its public interface, as if they had been listed by `export`. Chains through
a facade carry methods, native type/value constants, required words, infix
syntax and macros. Private helpers and macro handlers retain their original
homes; runtime caller overrides still work. Repeated imports and overlapping
explicit exports do not duplicate declarations.

Other roots check a cyclic interface and its entry-dependent precedence,
explicit sibling wildcards, and an automatically aggregated folder.
Leading-dot imports resolve relative to the source file's folder, both at the
tree root and inside `ring/`. Absolute and relative spellings of the same import
coalesce; `.bundle.*` retains ordinary wildcard behavior.
