# Code Quality Rubric

Self-documenting code:

- Minimal comments. Code should be self-explanatory.
- Inline comments with codes are only used for explaining subtle behaviors.
- All public API method should have proper docstring documentations.
- A Class should have a documentation string describing the class's purpose or it abstractions.
- All comments should be extremely concise. Everything comes second to conciseness.

Don't Nest Code:

- Nesting code blocks must be avoided.
- Prefer "flat" code, maximum 1 nested block.
- If you have to, the maximum code block depth is 2.

Bad Naming Patterns:

- Don't name variables using single letter: Ex: var x; var y;
- Don't use abbreviations for variable names.
