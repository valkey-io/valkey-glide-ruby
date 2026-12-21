# Code Quality Rubric

- Make intent clear through names and code structure.
- Use inline comments only to explain subtle behavior or constraints. By default, do not add comments.
- Keep control flow shallow so readers can see which conditions must hold for an operation to run. Nesting limit is enforced by [RuboCop's `Metrics/BlockNesting` check](../.rubocop.yml).
- Don't use single-letter variable names. Enforced by RuboCop.
- Avoid using abbreviations for names.
