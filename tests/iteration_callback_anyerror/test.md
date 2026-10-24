# Fold failure sets are finite

An `anyerror!int64` callback cannot determine a finite fold status. Construction
rejects the open failure set instead of silently widening the protocol.
