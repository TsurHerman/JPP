# Right association cannot silently swallow a left-associative word

Two binary words share precedence 30 but disagree about associativity. Starting
the chain with the right-associative word must require parentheses too, even
though its right operand is parsed recursively.
