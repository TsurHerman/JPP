# One spelling has one grouping rule

A declaration of `+` at precedence 11 conflicts with the declaration at
precedence 10 imported explicitly from `Base.Arithmetic`. The frontend rejects
conflicting visible metadata; standard syntax is not an implicit global rule.
