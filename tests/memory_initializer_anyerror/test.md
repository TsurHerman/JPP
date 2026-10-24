# Buffer initializer failure sets are finite

An initializer whose result is `anyerror!int64` is rejected. Buffer construction
combines allocation errors with a finite, explicit initializer error set.
