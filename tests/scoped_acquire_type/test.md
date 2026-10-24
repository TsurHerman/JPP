# Acquired resources are runtime values

An acquisition returning a type value cannot form a runtime resource scope.
Reject it before attempting to construct or consume its branded borrow.
