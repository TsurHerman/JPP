# Managed union payloads need a discriminant

An untagged native union containing a managed alternative cannot be retained or
released safely. Reject that representation even when this invocation creates
its scalar arm; tagged unions select their active payload during cleanup.
