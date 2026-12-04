# Base.Memory: owned element storage

Status: RUNS, 2026-10-24. This is the storage foundation
for source arrays. Postfix indexing RUNS as an ordinary `[]` call that
delegates to `read`. Prefix bracket construction, multidimensional shapes and
algebra remain separate layers.

The regression cases cover replacement, returned views, allocation failure,
partial construction, error-valued elements and scoped-borrow boundaries.
Full validation uses `zig build test demo probes -j4 --summary all`.

The three positive Memory cases cover 152 checks; bounded folding and source
finalizers each add 23 checks, with rejection cases for invalid types, escaping
captures and ambiguous error layers. Shared integer operations, reflection facts
and value staging have their own executable cases.

The interface is explicitly imported with `using Base.Memory`. `Buffer` is an
ordinary predicate identifying the library's native buffer/view representation.
The representation contains a shared managed owner and a contiguous range; a
view adds no new allocation. Raw elements remain behind the opaque managed owner.

## Small public interface

```jpp
values = buffer(int64, 3) do i { i + 10 }
```

`buffer(f, T, count)` constructs fully initialized storage of exactly T. The
initializer receives each zero-based index, once, in ascending order. T is an
explicit witness, so a zero-length buffer needs no sample element or callback
invocation. Callback applicability and return typing are still checked.

`buffer(f, T, count, allocator)` uses an explicit native `Allocator` value.
Otherwise the source wrapper calls the ordinary `defaultAllocator()` word,
whose default is the process-lifetime page allocator. Callers can supply another
policy through normal dispatch. Each backing allocation stores the allocator
chosen at construction; finalization does not consult the current caller or
look up a mutable global allocator. Its allocator context must outlive the buffer
and every view of it.

| Operation | Contract |
|---|---|
| `length(b)` | Number of elements in this buffer or view |
| `elementType(b)` | Exact stored type T |
| `read(b, index)` | Owned copy of one element; managed contents stay shared |
| `write(b, index, value)` | Replace one element while preserving ownership |
| `view(b, start, count)` | A checked contiguous view retaining the same backing |

Indices are zero-based. Reads and writes require an in-range index and perform
native bounds checks. Invalid indexing is a panic contract; constructing an
invalid view returns `InvalidRange`. Empty views at the end of a buffer are valid.
Nested views address their parent's visible range. Representation metadata is
not a public construction API, and native operations validate it before access.

The indexing surface is `a[i, j]` lowering to `[](a, i, j)`, with
the receiver and indices evaluated once in written order. `[]` is the ordinary
word being dispatched. Memory exports one method, `storage[index]`, which is
`read(storage, index)` with the same bounds contract; the `indexing` case
exercises it. Writes keep the explicit `write` word. This does not settle prefix
array literals, empty-literal element types or indexed assignment.

Construction returns finite errors for `OutOfMemory`, `InvalidSize`, or an
initializer failure. An initializer returning exactly T supplies data, including
when T is itself an error-valued type. Otherwise a finite `E!T` initializer is
fallible construction. There is no implicit error propagation in ordinary jpp
dispatch: this constructor explicitly implements that protocol.

Replacement accepts the exact element type and reassembles its compatible
tagged-union or finite error branches after ordinary dispatch refinement. It
performs no scalar conversion. Constructor inputs use a fixed explicit element
type; pure-error callbacks without a matching element type and open failure
sets are rejected.

A refined error name that could belong to more than one nested error layer is
rejected on replacement: its original layer is no longer known after dispatch.
Fully typed constructor data retains that layer. Preserving layer provenance
through arbitrary nested-error dispatch remains unbuilt.

## Owning elements, not just bytes

The managed runtime follows inline fields but does not traverse slice pointees.
Consequently `Managed([]T)` alone cannot own a dynamic collection of managed T.
This library deliberately supplies that missing element lifecycle:

1. Allocate raw slots, with an initialized prefix initially empty.
2. Retain each successful callback result in the next slot and extend the prefix;
   ordinary source cleanup releases the callback's temporary reference.
3. On failure, release initialized elements in reverse order and free the slots.
   No later callback runs and no partially initialized buffer escapes.
4. Publish a shared owner only after construction succeeds. Failure to allocate
   its control block also releases all initialized elements and the raw slots.
5. On final release, drop stored elements in reverse order, free their storage
   with its captured allocator, then let the core free the owner control block.

Replacement retains the incoming value before replacing and releasing the old
value. That order makes self-replacement and replacement through another view
safe. Reading retains a copy, so it can outlive a later replacement or destruction
of the buffer. A view retains the complete backing allocation, including elements
outside its visible range; it is not a separately allocated slice of elements.

## Source policy and backend leaves

Construction, publication, rollback, destruction order, initializer-result
classification and range decisions are jpp methods. Their successful/error and
true/false cases use ordinary dispatch. There is no native Memory algorithm.
The Zig surface supplies individual type facts, representation constructors,
allocation/free and checked slot access. Arithmetic and comparisons use the ordinary
Base words; type facts come from `Base.Reflection`, and explicit runtime
staging and the nothing value come from `Base.Value`. Owned slot exchange
retains the replacement, installs it and transfers the previous value back to
source; source cleanup then releases that previous value. Splitting this ownership
transfer into unrelated borrowed operations would break the ownership contract.

Two reusable machinery operations support the source library:

- `Base.Iteration.tryFoldRange(f, count, initial)` visits ascending indices with
  bounded traversal stack. Its result contains `state` and `status`. A finite
  callback failure stops the fold while preserving the last successful state,
  which Memory uses as its initialized prefix. Memory imports this ordinary
  library word directly.
- `jpp.createManagedWith` retains a source finalizer and its creation context in
  the ownership header. Memory supplies its source `releaseStorage` word. Later release
  invokes that saved callable, then drops the payload and finalizer captures.

Initializer facts are queried without executing the callback or allocating.
The exact-result rule, finite-error rule and runtime-element rule are source
dispatch decisions over those facts. Native static fact wrappers preserve staging
so returning a type does not depend on a runtime decision. `contains(storage, region)`
checks range containment without forming potentially overflowing endpoints.
Memory uses the same arithmetic, comparisons and iteration words as other source
code; it has no separate integer
policy. `defaultAllocator` is likewise an ordinary dispatched allocation policy.

This separation keeps library policy independent of its backend spelling.
An LLVM backend would still need to implement these primitives and replace the
current Zig-hosted compiler machinery; none is claimed here.

## Boundary of this increment

The storage traversal itself uses bounded stack space; callbacks and nested
element destruction can have their own recursion. The generic fold is available
separately, but matrix traversal and general iteration syntax are not introduced.
No partially initialized public buffer, resizing, implicit conversion, exclusive
mutation, cycle collection or concurrent sharing is introduced. Raw pointers
stored as elements retain their existing nonowning meaning. Shared mutation and
the core's scoped-borrow escape restrictions still apply.
