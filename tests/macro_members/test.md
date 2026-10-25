# Dot is an imported source macro

`Base.Member` exports the infix `.` declaration and its direct source definition
`@.(receiver, field) = syntaxProject(receiver, field)`. One root imports it
directly; another receives it through a reexport.
Named and numeric selectors remain unevaluated syntax, even when a local
binding has the same spelling as a field. Projections preserve native constant
identity, left-associated chains and projected callable invocation.

Receiver counters prove that expansion evaluates each receiver exactly once,
including chained projections and a projection used as a call target.
