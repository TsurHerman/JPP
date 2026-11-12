# Values, references, and lifetime

Status: RUNS. This is the source-language contract, exercised by `memory_model`,
`managed_values`, the managed/scoped rejection cases, and the collection workloads.
It builds on the existing ownership machinery; it does not port the isolated
Lean lease probe or introduce ownership keywords.

## Ordinary values

Records, tuples and closures have immutable fields. A local binding names an
already evaluated value. Passing it to an ordinary method does not consume it.
Constructing another record or collection produces a new value; the original
remains usable. In particular, `ys = map(f, xs)` does not grant permission to
rewrite `xs` or invalidate its binding.

Value immutability is structural. A field can contain an explicit reference to
mutable state. Copying that field preserves the reference's identity; it does
not copy or freeze the referenced state. `Managed` handles and `Base.Memory`
buffers are such references. Native interop pointers are explicit foreign
references with a trusted lifetime contract, not automatically owned storage.

## Owning and borrowing

- Each materialized source result owns its stored managed references.
- Parameters and temporary call packs borrow for the synchronous call.
- Returning a value establishes an owned result before the callee releases locals.
- Tuple/record construction, projection and closure capture retain stored references.
- Two names for one ANF value do not create two owners. Two stored fields do.
- Owning traversal follows aggregates and active sum payloads. It never guesses
  ownership of raw pointer pointees or extends a scoped borrow's lease.

The compiler currently implements sharing using single-thread reference counts.
It releases locals in reverse creation order on ordinary function exit, including
error returns and discarded results. The last reference invokes the creation-time
finalizer exactly once. Finalizers can observe this order; this increment does not
move them to last use. The generated driver also releases every main result.

Owning storage must have a determinate runtime layout and active alternative.
Managed references in comptime fields or untagged unions are rejected during
result typing, including `returnType` queries that never execute the function.
Managed/borrowed backing fields stay opaque, and scoped references cannot escape
their region through an aggregate, sum, managed container or closure.

## Callable and mutable state

A closure is an ordinary owning struct with immutable captures and saved dispatch
context. Returning it keeps its captured owners alive. Copying it shares explicit
references in those captures. A callback that updates such a reference is stateful;
immutable capture fields do not make the call pure. No separate closure lifetime
or reference-counting convention is needed. General user-defined callable-record
dispatch remains separate from the currently supported closures and bound words.

Shared mutation remains explicit in the reference API. Unique ownership, exclusive
mutable borrows and `owned`/`give` syntax are not introduced here. Reference cycles
are not collected. Unsafe native operations, foreign pointer lifetimes, concurrency,
panic unwinding and cancellation remain outside the checked source contract.

## Storage and traversal

`Base.FixedArray` now constructs an ordinary source record containing an element
type witness and a positional tuple. `vector(; T = int64)` is explicitly typed
empty storage. Construction, reconstruction, access and transpose are jpp bodies;
native leaves only inspect type metadata and report bounds failure.

`Base.Collection` authors `map`, `zipWith`, `fold` and `flatMap` using ordinary calls
and shrinking positional packs. Storage providers implement `items` and `fromItems`.
The algorithms do not know the provider's record layout. Evaluation remains eager,
once per element, in written/index order. Callbacks retain their construction context.

This establishes fixed-size source storage, not a runtime-sized immutable sequence.
Traversal is specialized by pack shape; runtime indexing currently scans it. There
is no constant-stack, optimal-copying or storage-reuse claim. Those optimizations
must preserve values, reference identity and observable cleanup. Native array ABI
conversion, persistent dynamic storage and reuse analysis are later work.
