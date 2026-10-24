# Definition punctuation stays reserved

The infix mechanism cannot redefine the structural definition/binding token
`=`. Quoting it does not bypass binary-symbol validation. Member `.` is now an
imported macro and is covered separately by the macro member cases.
