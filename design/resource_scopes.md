# Dispatched cleanup with one scope primitive

Status: source scoped resources RUNS, 2026-10-24; native probe VALIDATED,
2026-10-22. [Source scope cases](../tests/scoped_resource/test.md) and fourteen
`scoped_*` rejection cases exercise the new boundary; [runtime matvec](../tests/runtime_matvec/test.md)
applies it to real allocation, affine views and pooling. `zig build scope-probe` runs
`spike/scopeprobe.zig` against the active `src/jpp.zig`, plus a cleanup-error
rejection check. It is also part of `zig build probes`. Source callable values now
RUN via [do blocks](callables.md), added 2026-10-23. Runtime matrix-vector
multiplication now motivates the source boundary described below. General
exclusive ownership and borrowing remain OPEN; [managed values](managed_values.md)
separately support shared owned returns. Neither interface gives ordinary
Zig grounds ambient access to caller context.

## The useful split

The host controls **when** cleanup happens. Ordinary jpp methods control **what**
cleanup does. The primitive is small:

```zig
pub fn ensure(body: anytype, cleanup: anytype) @TypeOf(body).Return {
    if (@TypeOf(cleanup).Return != void)
        @compileError("cleanup must return void");
    defer cleanup.run();
    return body.run();
}
```

Both actions can be deferred jpp calls: a word, its captured argument pack and
its caller context. Capturing evaluates/copies arguments now but does not call
the word. `run` uses the normal `jpp.call`; it retains type identity and runtime
enum dispatch. Each action carries its own context. No runtime registry or
function-name lookup is needed; the existing specializer resolves the calls.

The resource adapter composes ordinary `acquire`, `use` and `release` words:

```zig
const acquired = jpp.call(ctx, "acquire", .{request});
const resource = try acquired; // for the fallible acquisition case
return ensure(
    bindCall(ctx, "use", .{ job, resource }),
    bindCall(ctx, "release", .{resource}),
);
```

The implementation also accepts infallible acquisition and preserves the body's
return type in that case. Fallible acquisition joins its finite error set with
the body's error set. This explicit adapter performs the `try`; dispatch itself
still supplies no implicit propagation. Failed acquisition installs no cleanup.

`release` can be an ordinary body calling `beforeRelease` and `destroy`. A
caller can override the audit hook deep inside that body, or replace `release`
with a pooling policy. The body has the same extension mechanism: the probe's
`use` calls `compute`, which the caller can override. Caller-first context,
specificity, declaration homes and dependency collapse remain the active
resolver's responsibility. Keep the full context when constructing actions:
collapsing it for `use` and reusing that reduced context for `release` would lose
cleanup-only overrides.

## The source step driven by runtime matvec

An output vector needs storage whose size is known only at runtime. A row or
transpose is a different coordinate map onto existing storage, not a new owner.
Releasing an allocation while such a map remains usable leaves a dangling view.
Returning a closure that captures the map has the same problem as returning the
map directly.

The bounded next step is `Base.Scope.withResource`: acquisition and release are
explicit context-carrying callables, and a `do` block consumes a scoped borrow.
The core receives a zero-argument acquisition callback, so acquisition happens
inside the scope. Passing the result of a fallible acquisition eagerly would
instead allow ordinary error dispatch to happen before the scope is entered.
The request-taking library overload builds that acquisition callback:

```jpp
using Base.Scope

withResource(request, acquire, release) do buffer {
    checksum(buffer)
}
```

`acquire(request)` produces the resource. After success, the core wraps it in
`Borrowed(Region, Payload)`, invokes the consumer, and calls `release` with that
same borrow on ordinary exit. Acquisition failure skips both consumer and
release. Cleanup must return `nothing`; finite acquisition and consumer error
sets are preserved in the result. The three callbacks retain their own captured
dispatch contexts. No additional ambient context enters them from the core.

Acquisition must expose a successful runtime payload type, either directly or
inside a finite error union. A bare error set has no owner type with which to
specialize the consumer; a type-valued acquisition is not a runtime resource.
Both are rejected. A consumer may also return a bare finite error set.
Open `anyerror` acquisition or consumer results are rejected explicitly.

The scheduling primitive enforces exactly one release after successful
acquisition. The selected release implementation decides whether that means
freeing memory, returning it to a pool, or ending another resource lease. A
replacement implementation of the whole `withResource` word is responsible for
its own behavior; it does not inherit the native primitive's guarantee.

### The result must not retain the closing scope

The consumer result type is checked recursively for the current region through
stored aggregates, error-union success payloads, pointers and closure captures.
A result retaining that region is rejected before execution. A scalar or an
independent value may return. A borrow belonging to an outer scope may pass
through an inner scope, provided it contains no dependency on the inner one.
The rule is region-specific; rejecting every pointer would reject valid results.

Raw backing data is opaque to ordinary source projection and splatting. Without
this restriction, `buffer.value` could discard the region marker and defeat the
result check. Native view adapters may inspect the backing data; a derived view
uses `jpp.reborrow(parent, view)` to retain its region. Constructor identity
authenticates the marker rather than trusting a same-spelled user field.

Region identity belongs to a scope specialization, not a freshly generated
runtime token. This can conservatively reject a result when distinct dynamic
invocations share that specialization. The check inspects possible stored types,
not runtime control-flow evidence that a particular pointer is null or an error
branch is taken.

This is a structural result-boundary rule with trusted native adapters. It does
not prove absence of aliases stored by native effects, exclusive access, linear
ownership, or correct behavior of an arbitrary release implementation. Native
code can erase a marker or leak a raw pointer; such code is outside this promise.
Source closures still copy captures shallowly. Managed captures now retain their
backing under the separate shared-ownership contract. An independent managed
body result can return, while a managed container holding the current scoped
borrow is still rejected. The primitive drops its managed acquisition reference
after explicit cleanup; cleanup must not manually consume that borrowed reference.
Raw-pointer ownership is not inferred from a shallow struct copy.

The primitive releases at lexical scope exit. It does not move cleanup to the
last use, and the isolated Lean probe does not prove this new implementation.
Panic, process termination, asynchronous cancellation and thread lifetimes remain
outside the synchronous contract.

## Native probe evidence and limits

The probe exercises real allocations through `std.testing.allocator`, so leaked
buffers fail tests. It checks acquisition and request production once, cleanup
after result production, body-error cleanup, acquisition-error bypass, finite
error sets, caller overrides in body/cleanup dependencies, pooling, caller order,
an infallible non-memory lease, delayed execution with captured values and runtime
enum cases, and nested error exits in reverse acquisition order. A negative
compilation check rejects fallible cleanup instead of silently dropping errors.
These are native probe promises, not new source-language promises.

Cleanup returns `void`; a fallible close operation must choose an explicit policy
inside its adapter. Reporting a close failure alongside the body result would
need a separate result-combining protocol. The guarantee covers normal returns
and returned errors, not panic unwinding, process termination, or asynchronous
cancellation. Zig `defer` executes on ordinary scope exits; it is not a general
unwinding mechanism. See the [Zig reference](https://ziglang.org/documentation/0.16.0/#defer).

This is deterministic cleanup, not a borrow checker. Captures are shallow copies;
actions are copyable and can be invoked again. A body can return a borrowed slice,
store an alias elsewhere, or release the resource itself. The final probe test
returns a slice descriptor after cleanup and inspects only its length, never the
freed allocation: the API does not reject that escape. Returning pointers cannot
simply be prohibited, because independently owned and static pointers can be valid
results. Ownership transfer, lifetime relationships and exclusive access remain
separate contracts. Scoped cleanup removes repetitive release calls while leaving
those memory-model decisions open.
