# Splats cannot erase ownership

A named pack splat cannot unpack a managed handle into its backing control
pointer. Ordinary records containing managed handles remain valid packs.
