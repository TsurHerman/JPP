# Source resource scopes with structural result protection

`using Base.Scope` exposes `withResource(acquire, release) do resource { ... }`.
Acquisition is a zero-argument callable; the body and release receive the same
branded borrow. The request overload packages `acquire(request)` as a delayed
call. Every callable retains its own captured dispatch context. Release must
return nothing and executes once after a successful acquisition, including
returned body errors. Failed acquisition skips the body and release.

The two roots check scalar results, finite error sets, nested reverse cleanup,
request forwarding, and caller-selected acquisition/release methods. An outer
scope's borrow may return through an inner scope while its owner remains alive.
Independent string storage and a closure capturing only a computed scalar are
valid results; this is not a blanket prohibition on pointer-backed results.

The compiler rejects a current-region borrow in a result, including nested
records, closure captures and error payloads. Ordinary source cannot extract the
native payload with field projection or splatting. Trusted native adapters may
unwrap payloads and create reborrows. These checks protect the structural result
boundary, not arbitrary Zig stores, casts, forged aliases, general ownership
transfer, panic unwinding or asynchronous lifetimes.
