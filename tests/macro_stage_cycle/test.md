# A handler cannot require itself before it has been expanded

The direct definition `@loop(expression) = @loop(expression)` invokes its own
macro. Preparing the private `@loop` implementation therefore requires the same
unfinished expansion stage. The frontend diagnoses the stage cycle rather than
recursively compiling handlers forever.
