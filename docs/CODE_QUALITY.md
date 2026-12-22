# Code Quality Rubric

- Make intent clear through names and code structure.
- Use inline comments only to explain subtle behavior or constraints. By default, do not add comments.
- Keep control flow shallow so readers can see which conditions must hold for an operation to run. Nesting limit is enforced by [RuboCop's `Metrics/BlockNesting` check](../.rubocop.yml).
- RuboCop flags single-letter variable names. Keep existing single-letter keyword arguments for public API compatibility. Use `# rubocop:disable Naming/VariableName -- Allow single-letter API keyword compatibility.` on the declaration and its references.
- Avoid using abbreviations for names.
