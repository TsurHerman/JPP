# Decimal tokens and member punctuation have distinct boundaries

One root imports only assertions and checks that decimal literals and module
constants require no dot syntax. A second imports `Base.Member` and checks
that `tuple.0.1` remains two numeric projections rather than a decimal token.

A third root imports an independent dot macro that returns its receiver.
This isolates token boundaries for decimal and string receivers followed by
named or numeric selectors, without requiring those values to support native
projection. Decimal spelling remains data even when a dot follows immediately.
