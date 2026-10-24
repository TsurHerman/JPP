# A managed box cannot prolong a scoped lease

Wrapping a scoped borrow in a shared native allocation does not make the
borrowed resource outlive its scope. Result validation follows the managed
control's payload and rejects its dependency on the closing region.
