# Each root's main result is released before its verdict

One root returns two managed handles in a tuple; another returns a closure
capturing a managed handle. Each allocation registers a pending harness failure
that only its finalizer clears. These programs contain no ordinary checks whose
failures could be masked. The multi-program driver must recursively release each
main result before calculating that root's failure count, independently of root
order. Ignoring either returned value makes its root fail.
