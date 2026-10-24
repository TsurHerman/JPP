# The driver releases a single main result

`main` returns an owning handle. Its constructor registers one pending harness
failure, which only its native finalizer clears. There are no ordinary checks
whose failures could be masked. The generated single-program driver must drop
the returned result before judging the program; discarding it without cleanup
leaves the pending failure and fails this case.
