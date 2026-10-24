# Fresh names remain unique across nested expansion rounds

The outer macro preserves an inner invocation in a generated binding. When
that invocation expands in a later round, its fresh name must differ from
the outer name and every other expansion, despite sharing the same hint.

Each pair of nested expansions binds one effectful producer and doubles its
result twice. The caller's same-spelled binding survives, and explicit capture
continues to resolve its local callable across both expansion rounds.
