# Reexporting a helper does not reexport its operators

A provider imports arithmetic and uses `+` inside its exported `sum` helper.
The bridge reexports only `sum`. Neither boundary exports `+`, so the final
importer's infix addition is rejected. Syntax stays with the exported word,
not every public method whose body happens to use it.
