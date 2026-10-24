# Base.Memory: owned element storage

Status: RUNS, 2026-10-24. This is the storage foundation
for source arrays. Bracket syntax, multidimensional shapes and algebra remain
separate layers.

Validation: `memory_owned`, `memory_failures` and `memory_sums` pass 134 checks;
five rejection cases preserve element-type, finite-error and scoped-borrow
boundaries. `zig build test demo probes -j4 --summary all` passes 587/587 build
steps and 92/92 machinery/probe tests, including all language cases and the demo.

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

## Owning elements, not just bytes

The managed runtime follows inline fields but does not traverse slice pointees.
Consequently `Managed([]T)` alone cannot own a dynamic collection of managed T.
This library deliberately supplies that missing element lifecycle:

1. Allocate raw slots, with an initialized prefix initially empty.
2. Move each owned callback result into the next slot and extend the prefix.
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

## Boundary of this increment

The storage traversal itself uses bounded stack space; callbacks and nested
element destruction can have their own recursion. It does not implement matrix
traversal, reduction or a general iteration surface.
No partially initialized public buffer, resizing, implicit conversion, exclusive
mutation, cycle collection or concurrent sharing is introduced. Raw pointers
stored as elements retain their existing nonowning meaning. Shared mutation and
the core's scoped-borrow escape restrictions still apply.
