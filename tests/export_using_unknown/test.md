# Re-export imports validate module paths

`export using` resolves the same module paths as `using`, including leading-dot
paths relative to the source file's folder. An unknown path is
rejected during interface assembly, before body parsing or Zig compilation.
