# Managed values cannot become module constants

A native fixture describes a statically known managed handle without creating
a runtime allocation. Source use of that value is rejected even inside an unused
body: static availability cannot silently omit runtime ownership bookkeeping.
The diagnostic occurs before the undefined fixture value could be inspected.
