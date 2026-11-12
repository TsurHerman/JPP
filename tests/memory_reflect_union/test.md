# Return reflection enforces owned-storage legality

The native function is never executed. Its result type nevertheless contains an
untagged owned alternative nested after a valid owning arm, so `returnType` must
reject it during typing. Validation must inspect every arm, not stop after finding
one managed reference. A cleanup operation cannot safely determine which untagged
alternative owns references.
