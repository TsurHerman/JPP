# Standard and independent syntax conflict when both are visible

An independent provider's right-associated `+` at precedence 30 is valid on its
own. Importing both it and `Base.Arithmetic` exposes incompatible declarations
for `+`, so header resolution rejects the conflict even without an infix call.
Import order cannot select a parsing rule.
