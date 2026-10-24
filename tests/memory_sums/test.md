# Sum values are owned buffer elements

An explicit element type distinguishes stored data from constructor failure.
When the initializer returns exactly the declared error-union type, both errors
and successes are elements. A callback with a different finite `E!T` result
instead uses the constructor's fallible protocol.

Reads and writes use ordinary eager finite dispatch. Replacement reassembles
authenticated tagged-union variants and compatible error branches into the
declared element type without numeric conversion. Tests cover active managed
payloads, empty/error alternatives and self-replacement. Finalizer counts and a
debug allocator check all replaced and surviving owned contents are released.
