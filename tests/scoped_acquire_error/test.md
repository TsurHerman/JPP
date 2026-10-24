# Acquisition needs a possible owner

A pure error-set acquisition has no successful owner type. The scope rejects
it deliberately; a fallible acquisition must return a finite error union whose
success payload is the owner.
