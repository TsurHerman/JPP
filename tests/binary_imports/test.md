# Binary syntax follows the word's public interface

An exported word carries its binary-keyword declaration through `using`, an
explicit folder facade, reexports, wildcard aggregation and public import
cycles. The importer does not repeat the declaration. Identical visible
metadata coalesces when two import routes expose the same spelling.
An alternate sibling exports conflicting `<+>` metadata, but the facade does
not import it. The unused synthetic wildcard interface must not make that
hidden sibling conflict with the facade's selected word.

The main program overrides `<+>` while `grouped` keeps the tree authored in
the library: `a + (b <+> c)`. Ordinary caller-first dispatch chooses the new
implementation without reparsing the body.

The library's private `secret` groups right at precedence 25. The caller has
its own private word with the same name, grouping left at precedence 20.
Neither syntax nor implementation escapes the private declaration home.
