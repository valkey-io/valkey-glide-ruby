# GLIDE Ruby bug bash

Use `bug-bash` to find reproducible bugs in an installed Valkey GLIDE Ruby gem. It exercises the public Ruby API against a disposable Valkey server and records the behavior a Ruby application would see. [Skill instructions](SKILL.md)

## How a run works

Give the agent the target gem and public docs for that build. It checks Ruby, the installed gem, and Valkey connectivity before delegating focused Ruby probes. It repeats a suspected bug on a fresh server and records the expected behavior, the observed result, and the probe IDs. The default session is one hour, with the final 30 minutes for collecting results, cleanup, and reporting.

GitHub Actions displays the Markdown report in the job summary and saves the Ruby scripts and their results as artifacts. Publishing can also update a rolling comment on the configured tracking issue. [Report template](report-template.md) · [Nightly workflow](../../../.github/workflows/nightly-bug-bash.yml)

## Requirements

- A compatible Ruby runtime, the target `valkey-glide-rb` gem, and a disposable Valkey server. If setup is missing, the skill asks for confirmation before continuing. An unattended run records the blocker.
- For the included Docker fixture, Docker, Python 3, and a gem with a Linux native library for the container architecture. The image supplies Ruby and Valkey 9.2. [Fixture setup and scripts](scripts/README.md)
- For GitHub Actions, an AWS OIDC role that trusts the workflow's GitHub ref and can invoke Claude Opus 5.5 in Bedrock. Set `NIGHTLY_BUG_BASH_ROLE_ARN` to enable scheduled runs and `NIGHTLY_BUG_BASH_ISSUE` to select the tracking issue.
