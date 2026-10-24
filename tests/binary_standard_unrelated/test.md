# An unrelated Base import does not supply arithmetic grammar

`using Base.Test` selects assertions only. It does not expose `+` syntax from
its sibling `Base.Arithmetic`; infix addition is rejected by the frontend.
