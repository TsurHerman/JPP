# Managed values: natural returned arrays

The source-level distinction between immutable values and explicit references is
defined in [the memory model](memory_model.md). This document describes its current
reference-counting implementation and native ownership boundary.

Status: RUNS, 2026-10-24. `tests/owned_matvec` executes ordinary
`y = A * x`, with returned vectors, views and closures retaining their storage.
The earlier scoped-matvec experiment remains a resource-scope regression case.
`tests/managed_values` isolates value boundaries, callback adapters and exact
finalization; `managed_*` rejection cases pin opacity, staging and lease limits.
The owned matrix workload passes 72 assertions across three caller contexts;
the isolated value case passes 35. Driver cases also return owned main results.
Validation includes `zig build test demo probes -j4 --summary all`, all language
cases and the demo. `managed_finalizers` adds source-defined finalizer context,
capture ownership and allocation-failure coverage.

## The discrepancy exposed by the workload

The scoped example put too much application logic in Zig: native code traversed
rows, reduced elements, constructed views and decided when computation stopped.
Requiring a consumer callback around every allocated result also avoided the
ordinary application interface: construct arrays, multiply them, use the result.

Runtime source recursion with explicit return annotations already expresses
bounded loops. The missing lifetime rule is more fundamental. If a returned
vector and a transpose share the same allocation, leaving the creating function
must keep that allocation alive; copying either descriptor must not arrange a
second unconditional free.

The chosen step is automatic shared ownership for explicitly managed native
representations. It gives source code natural returned values without inventing
unique ownership or an exclusive-borrow proof. A view is an ordinary source
record containing an opaque managed backing handle and its coordinate metadata.
Its metadata and numerical algorithm can therefore be jpp code.

## Source ownership rules

- Each materialized runtime ANF result owns its managed references. A local
  binding aliases that result; it does not create a second owner merely by giving
  the same value another name.
- Parameters and temporary call-argument packs borrow for the duration of the
  call. Returning a parameter, field or local produces an owned result.
- Record, tuple and closure construction retain copied managed references.
  Projection retains its selected value. Two fields containing the same handle
  own two references to one allocation.
- Source return retains its selected result before releasing local results in
  reverse creation order. Returned errors follow the same cleanup rule. An
  ignored result is still released.
- Generated program drivers release the result of each `main` before judging
  that program's checks.

For `A = f(a, b)`, evaluating the right-hand side produces the owned value;
`A` names that value. The binding is an ownership boundary, not a command to
destroy its contents or to add another reference just for the name. Destruction
occurs at the last release, so returned views and captured aliases can outlive
the function that first bound `A`. Current bindings are immutable. Replacing an
existing binding remains unbuilt; any future replacement must obtain the new
value before releasing the old one, as element replacement already does.

Binding and materialization are separate concepts. An ordinary operator could
return a deferred expression owning its operands; binding that expression need
not compute an array. Deferred arithmetic and any explicit or destination-driven
materialization protocol remain OPEN. This ownership increment does not make
`=` an implicit evaluator or introduce assignment dispatch.

Retaining and releasing traverse stored records, tuples, arrays, active tagged
union alternatives, optional values and successful error-union payloads. Closure
captures are stored fields and obey the same rule. Raw pointers and slices do
not imply ownership of their pointees. `Borrowed` values from `Base.Scope` remain
nonowning; copying one does not extend its lease. The existing region escape
check still applies to them.

Managed control fields are opaque to ordinary source projection, splats and pack
extraction. A source view may expose its backing *handle*, because copying that
handle retains the allocation; it cannot expose the raw pointer through that
handle. Live managed references in static fields and managed fields in untagged
unions require separate policies and are rejected in this increment.

## Native boundary

`Managed(Payload)` identifies an authenticated reference-counted control block.
`createManaged(allocator, payload, finalizer)` creates its first owned reference
and retains inline managed children of the borrowed payload. Failure consumes
nothing. The allocator must outlive the control block. Native code accesses the
payload through `managedValue`; source code cannot project it.

The last release invokes the finalizer selected at construction, then releases
the payload's inline managed children and frees the control block. The finalizer
owns cleanup of raw resources, not another release of those same managed
children. A payload may retain a contextual disposal callback, so its policy
comes from allocation rather than the context that happens to drop the last
alias. Finalization returns nothing.

`createManagedWith(allocator, payload, callback)` provides that source-callable
finalizer directly. The same header allocation retains both borrowed payload and
callback; allocation failure retains neither. Its last release invokes the saved
callback with the borrowed payload, releases inline payload children and callback
captures, then frees the header. The type remains `Managed(Payload)` independently
of callback context. Because that hides the capture type, scoped borrows anywhere
inside a finalizer capture are conservatively rejected, even when this particular
owner might be released before the scope closes.

Native grounds receive borrowed arguments. Their ordinary return is treated as
borrowed and retained at the source boundary. `jpp.owned(value)` explicitly
transfers an already-owned native result; the marker is unwrapped at that
boundary. Public native `jpp.call` and `jpp.apply` return owned values. Native
callback adapters must transfer or release those results, including replaced
fold accumulators. `jpp.retain` produces an owned copy and `jpp.release` consumes
an owned reference. These operations belong to native adapters; normal source
code does not balance them by hand.

Transfer grounds currently use inferred return types: the marker is their native
result type and the call boundary exposes its payload type to source. A native
ground explicitly annotated `::T` still requires a Zig expression returning T,
so it cannot directly return `owned(T)`. Put a source return annotation on an
ordinary wrapper around the inferred native leaf when needed. This preserves
expected-type coercions in existing annotated grounds; general ownership-aware
native return annotations remain unbuilt.

The distinction matters: retaining a fresh allocation's transferred reference
again would leak, while accepting a borrowed native alias as a transfer would
free it too soon. Existing generic tuple/array/callback adapters must follow the
same boundary as new allocation primitives.

## Deliberate limits

This is single-thread reference counting with shared mutation. It does not
perform copy-on-write or give aliases independent contents. Reference cycles are
not collected. Arbitrary native pointer casts, unbalanced retains, stores into
native caches, incorrect finalizers and allocator lifetimes remain trusted
adapter responsibilities. Panic, process termination and asynchronous
cancellation are not normal lexical returns.

`Base.Memory` now supplies the element lifecycle for dynamic owned buffers on top
of this core. It explicitly owns slice elements, replaces them safely and rolls
back partial initialization; the core still does not implicitly own arbitrary
pointer pointees. See the [storage contract](memory.md).

Cleanup is at function exit, not inferred last use. Recursive source traversal
can retain local values across recursive calls and does not yet promise constant
stack or minimal peak memory. Optimizing those lifetimes must preserve observable
finalizer behavior or introduce an explicit policy. `Base.Iteration.tryFoldRange`
now offers bounded iteration with an explicitly owned state and early error
status. Its callback still obeys ordinary sum refinement; wrapping an error-valued
state in a record preserves it as data at source call boundaries. General iteration
syntax, nominal source types, unique ownership, exclusive writes and concurrent
sharing remain separate development steps.
