# A handler cannot require itself before it has been expanded

The handler's body invokes its own registered macro. Preparing the handler
therefore requires the same unfinished expansion stage. The frontend diagnoses
the stage cycle rather than recursively compiling handlers forever.
