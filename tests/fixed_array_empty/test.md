# Mapping an empty array needs an explicit result witness

The generic collection algorithm rejects an empty map instead of running a callback on a
fabricated input to discover its output. Empty fold is supported with its seed.
