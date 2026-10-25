# Stage dependency discovery includes callback signatures

Both direct macro definitions construct and invoke a `do` callback that returns
its captured input expression. One callback annotates its unused input with a private type
alias; the other uses a private predicate. Those names appear only in the
anonymous signatures, not their bodies.

Preparing the macro execution stage must retain both declarations and their
original lexical homes. They are implementation dependencies, not exports the
caller's module must import or names discoverable only from ordinary calls.
