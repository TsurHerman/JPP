# Re-exporting a requirement supplies no implementation

A public declaration-only word passes through `export using`. Calling it
without a provider remains a missing-method error, not an undeclared word or
a synthetic fallback implementation.
