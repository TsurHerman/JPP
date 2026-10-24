# Shared ownership is distinct from a scoped borrow

A managed handle cannot masquerade as the parent of a scoped reborrow. Shared
views retain an owning handle in their ordinary record; `reborrow` preserves an
existing scoped region and does not manufacture one for an owner.
