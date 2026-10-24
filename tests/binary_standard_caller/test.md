# Caller context cannot supply a library's parsing rules

A library declares the required word `+` and uses it infix without importing
or declaring syntax. Its caller imports `Base`, but that caller context cannot
repair the library's missing parsing rule. The frontend rejects the library
body before dispatch can choose an implementation.
