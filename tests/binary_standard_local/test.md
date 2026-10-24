# Defining an operator method does not define its grammar

A local `+` method supplies its implementation but no binary declaration.
`1 + 2` is rejected; prefix calls and callback values remain available, as
the positive `binary_standard_custom` case demonstrates.
