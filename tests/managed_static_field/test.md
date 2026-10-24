# Runtime ownership cannot live in a static field

A record with a comptime managed field would evade runtime cleanup. The type is
rejected before its undefined metadata fixture is read or retained.
