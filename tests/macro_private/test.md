# Private macro registration stays in its declaring source file

The provider can use its private `hidden` macro inside an exported helper.
Importing that helper does not import the macro registration, so an external
`@hidden` invocation is rejected.
