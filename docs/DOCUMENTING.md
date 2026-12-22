# Documentation Guidelines

This document is the authoritative documentation reference for Valkey GLIDE Ruby client. Follow these guidelines to ensure consistent documentation across the board.

Edit only documentation in scope. Keep existing wording unless the task requires a change.

## API Documentations

All public API must be documented following YARD's [Getting Started Guide](https://rubydoc.info/gems/yard/file/docs/GettingStarted.md). Specific rules are defined in [`.yard-lint.yml`](../.yard-lint.yml), and we use `yard-lint` as our linter. It requires Ruby 3.3+.

```bash
bundle exec rake lint:yard
```

The linter checks only the public class and module source files listed in `YARD_PUBLIC_API_FILES` in the `Rakefile`. Keep that explicit allowlist current when adding or moving public APIs; do not add internal implementation files. The linter validates existing docstrings but does not require documentation on methods that have none.

Before opening a pull request, run the documentation linter with Ruby 3.3 or newer

Writing guidelines:

- Format parameter descriptions as `@param [Type] name - description`. Omit the separator when no description is needed.
- Use `@return [void]` when a method has no meaningful return value.
- Omit `@raise` unless explicitly requested. When requested, document only errors that callers are expected to handle.
- Add `@since Valkey X.Y` if the command requires a minimum Valkey version newer than the [minimum version supported by Valkey GLIDE](https://glide.valkey.io/overview/#supported-engine-versions).
- Add `@see` with link to `https://valkey.io/commands` for commands.
- Use YARD tags instead of handwritten `Parameters` or `Returns` sections.
- Do not add `@raise` for validation owned by Valkey or GLIDE Core.
- Order tags according to `Tags/Order` in [`.yard-lint.yml`](../.yard-lint.yml).
- Use `:name` to reference keyword parameters (e.g. `:nx`).

### Simplified Technical English

Use ASD-STE100 Issue 9 for public API descriptions, including the prose in YARD tags. Preserve API names, command names, code, and YARD tag syntax.

- Use active voice and simple verb tenses. Name the client, the server, or the caller when the distinction matters.
- Use at most 25 words per sentence in descriptions. In procedures, use at most 20 words per sentence and give one instruction at a time. Use the imperative and put any required condition before the instruction.
- Use the same term for the same concept. Use approved words in their approved meanings and forms. Use GLIDE and Valkey terms as technical nouns or verbs where the standard permits.
- Keep the articles and other words that make a sentence clear. Avoid contractions and semicolons.

Use the [Issue 9 rule catalog](https://github.com/AminBlg/SimpleEnglish/blob/01c43f690f33631d788e0af3055c1c07d5974128/skills/simple-english/references/rule-catalog.md) for rule numbers and software examples. Use the [official ASD-STE100 specification and dictionary](https://www.asd-ste100.org/) to verify exact rules and approved vocabulary.
