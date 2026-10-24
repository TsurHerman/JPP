# Sum values are owned buffer elements

An explicit element type distinguishes stored data from constructor failure.
When the initializer returns exactly the declared error-set or error-union type,
errors are data. Both alternatives of an exact error union are elements. A
callback with a different finite `E!T` result instead uses the constructor's
fallible protocol, including a tagged-union success payload whose initialized
managed child must be released on a later callback error.

Reads and writes use ordinary eager finite dispatch. Replacement reassembles
authenticated tagged-union variants and compatible error branches into the
declared element type without numeric conversion. Tests cover active managed
payloads, empty/error alternatives and self-replacement. Finalizer counts and a
debug allocator check all replaced and surviving owned contents are released.
Returned nested views compose nonzero origins, retain their backing, and check
their own logical extent, including empty views at the end.
