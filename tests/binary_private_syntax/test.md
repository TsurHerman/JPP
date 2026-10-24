# Private words do not export their syntax

The provider uses its private `%%` word in an exported method. Importing that
method does not expose the private word's infix syntax to the caller.
