# Import order cannot silently choose a parse

Two imported public words give `%%` different precedences. The frontend
rejects the conflicting syntax even when the current body does not use that
operator; ordinary caller-first dispatch priority cannot choose a parse rule.
