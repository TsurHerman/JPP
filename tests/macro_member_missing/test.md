# Dot syntax requires its ordinary library import

A record value does not implicitly expose the dot operator. Without importing
`Base.Member` or an equivalent exported interface, the source file has no dot
parsing rule and cannot project `.value`.
