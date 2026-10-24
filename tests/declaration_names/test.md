# declaration_names

A defined predicate word is a type-level value, including in ordinary signatures. Fresh uppercase names are variables. Only definitions in the declaring module and its imports supply signature identities.

The authored `WideSigned <: Wide` edge reflects a real subset: signed integers of at least 32 bits are wide integers. The checks distinguish the predicate identities from unrelated native types and verify the size restriction.
