# An exact callback input requires a known Boolean fact

An anonymous callback has one fixed body and validates its supplied pack.
A runtime bool is not a known true value, even if its current producer returns
true. Callback binding does not invent an overload table or a false branch.
Use a Boolean-accepting callback with a source decision inside its body instead.
