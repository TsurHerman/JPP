# Unknown directives are rejected

`@defineUnaryKeyword` is not a supported header declaration and is rejected
explicitly. Supported declarations have defined grammar; ordinary `@name(...)`
macro invocations instead require a visible macro registration.
