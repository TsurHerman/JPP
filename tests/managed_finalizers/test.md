# Captured source finalizers

`createManagedWith` retains an explicit source callable, invokes it once when
the last shared owner releases, and releases its captured managed values after
the finalizer returns. Its payload is borrowed during the call. The same managed
child may appear in both payload and callback capture without double destruction.

A callback constructs the resource before a receiver releases it. The receiver
has a more specific disposal policy, hidden behind a re-export facade at creation.
The policies record the descriptive labels `"creator"` and `"receiver"`; they
leave the resource payload unchanged. The finalizer still uses its creation
context. An actual failing allocator
rejects control allocation; neither payload nor callable captures are retained,
and the callback does not run. Counts and a DebugAllocator check cleanup after
source exercise frames exit.
