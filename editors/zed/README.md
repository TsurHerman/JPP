# JPP for Zed

Tree-sitter language support for `.jpp` files in [Zed](https://zed.dev), following the surface syntax in `src/jppc.zig`. It provides syntax highlighting, bracket pairing, auto-indentation, comment toggling, symbol outlines, and embedded `zig{...}` injection. Semantic IDE features such as diagnostics and go-to-definition are not included because JPP does not yet ship a language server.

## Install in Zed

1. Ensure `[grammars.jpp]` in `extension.toml` points to your local JPP repository path (`repository = "file:///Users/<you>/JPP"`) and that `editors/zed/` is committed at `HEAD` (Zed fetches grammar sources from git `HEAD`).
2. Open Zed and open the Command Palette (`Cmd+Shift+P` on macOS, `Ctrl+Shift+P` on Linux/Windows).
3. Run **`zed: install dev extension`**.
4. Select the `editors/zed` directory inside this repository (`/Users/<you>/JPP/editors/zed`).

Zed downloads `wasi-sdk` automatically on first build and compiles `tree-sitter-jpp/src/parser.c` and `tree-sitter-jpp/src/scanner.c` to WebAssembly.

For embedded `zig{...}` highlighting, also install the **Zig** extension from Zed's extension marketplace (`zed: extensions`).

## Rebuilding after grammar edits

After modifying files under `tree-sitter-jpp/` or `languages/jpp/`:

1. Regenerate `tree-sitter-jpp/src/parser.c` if `grammar.js` changed (`npx tree-sitter generate` inside `tree-sitter-jpp/`), and commit the updated grammar files so `HEAD` includes them.
2. Run **`zed: rebuild dev extension`** (or click **Rebuild** on the JPP card in `zed: extensions`).
