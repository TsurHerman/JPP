# Buffer initialization has an exact element type

An initializer returning Boolean cannot construct a buffer of `int64`. The
library does not invent a promotion or reinterpretation between element types.
