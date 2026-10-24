# Name operands cannot form a right-associated expression tree

Name mode accepts exactly one name or numeric selector as its right operand.
It therefore supports `left` or `none` association, not a recursively grouped
right-hand expression. The frontend rejects `right` with name mode instead of
silently grouping the source differently from its declaration.
