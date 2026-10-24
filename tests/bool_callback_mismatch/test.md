# A fixed callback body validates its exact Boolean input

A do block with a true pattern does not accept a known false value. There is one
anonymous body and no fallback overload to retry after binding fails.
