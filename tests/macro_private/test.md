# A private macro definition stays in its declaring source file

The provider directly defines `@hidden` and uses it inside an exported helper.
Importing that helper does not import the macro registration, so an external
`@hidden` invocation is rejected.
