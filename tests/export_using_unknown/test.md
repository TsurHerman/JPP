# Re-export imports validate module paths

`export using` resolves the same module paths as `using`. An unknown path is
rejected during interface assembly, before body parsing or Zig compilation.
