# Macro invocations require a visible registration

`@absent(1)` names no locally registered or imported macro. The frontend
rejects it instead of treating it as an ordinary call or an unknown value.
