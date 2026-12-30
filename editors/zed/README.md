# JPP for Zed

Tree-sitter language support for `.jpp` files in [Zed](https://zed.dev), following the surface syntax in `src/jppc.zig`. It provides syntax highlighting, bracket pairing, auto-indentation, comment toggling, symbol outlines, and embedded `zig{...}` injection. Semantic IDE features such as diagnostics and go-to-definition are not included because JPP does not yet ship a language server.

## Install in Zed

1. Open Zed and open the Extensions panel (`Cmd+Shift+X` on macOS, `Ctrl+Shift+X` on Linux/Windows), or press `Cmd+Shift+P` and run **`zed: install dev extension`**.
2. Click **Install Dev Extension** in the top-right corner of Extensions.
3. Select the `editors/zed` directory inside this repository.

Zed downloads `wasi-sdk` automatically on first build and compiles `tree-sitter-jpp/src/parser.c` and `tree-sitter-jpp/src/scanner.c` to WebAssembly.

For embedded `zig{...}` highlighting, also install the **Zig** extension from Zed's extension marketplace (`zed: extensions`).

## Rebuilding after grammar edits

After modifying files under `tree-sitter-jpp/` or `languages/jpp/`:

1. Regenerate `tree-sitter-jpp/src/parser.c` if `grammar.js` changed (`npx tree-sitter generate` inside `tree-sitter-jpp/`), and commit the updated grammar files so `HEAD` includes them.
2. Run **`zed: rebuild dev extension`** (or click **Rebuild** on the JPP card in `zed: extensions`).
