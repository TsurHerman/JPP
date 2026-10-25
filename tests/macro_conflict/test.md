# One macro spelling has one visible expansion handler

Two imported providers directly define `@identity` in different declaration
homes. Interface resolution rejects the competing registrations even without
an invocation; import order cannot choose which transformation applies.
