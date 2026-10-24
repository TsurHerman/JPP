# Declare the syntax of ordinary binary words

`@defineBinaryKeyword(symbol, precedence[, associativity])` supplies infix
grouping for ordinary words. This program declares punctuation and identifier
words, with the default left association, explicit right association, and
nonassociative words. Larger precedence binds more tightly, including the
accepted endpoints 0 and 255. Parentheses permit explicit grouping even when
adjacent declarations would otherwise disagree.

Declarations may use raw or quoted symbols, repeat identical metadata, and
interleave with imports and exports in the module header. They do not alter
prefix calls, callback values, `bindword`, `do` bodies or ordinary guards.
A binary word supplied as a callable input applies that input directly.
Operand producers remain eager, execute once, and preserve written order even
for right-associated trees. Comments, strings and native grounds do not declare
syntax. `using Base` supplies the standard arithmetic, comparison and Boolean
syntax, preserving its grouping. The identical local `+` declaration coalesces
with the imported rule.
