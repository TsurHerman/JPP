# A delivery policy reaches through two libraries

Two programs price the same two items at 2,000 cents each. The ordinary quote
adds a 500-cent delivery charge and returns 4,500. The member program imports a
free-delivery policy and returns 4,000. Both compute the same 4,000-cent goods
total using ordinary multiplication.

The path is `quote -> deliveredTotal -> deliveryFee`: neither `stats` nor
`pricing` imports the member policy. Caller-first context carries that policy
through both libraries, and only the delivery extension point changes. These
are real prices and fees, not altered arithmetic or unrelated sentinel results.
