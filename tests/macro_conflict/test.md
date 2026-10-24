# One macro spelling has one visible expansion handler

Two imported providers register the same macro spelling with different
handlers. Header resolution rejects the competing registrations even without
an invocation; import order cannot choose which parser transformation applies.
