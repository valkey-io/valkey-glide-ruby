---
name: bug-bash
description: Find reproducible bugs in an installed Valkey GLIDE Ruby gem through its public API. Use for exploratory black-box testing or when asked to verify a reported behavior against a particular build.
---

# Bug bash

Test the supplied gem the way a Ruby application would. Use the installed client, public documentation for the build, and disposable Valkey servers. Judge behavior by public return values, errors, and observable server state.

Use the build information and any prior findings to choose where to look. When working as an orchestrator, delegate distinct areas that can be explored in parallel and give each worker the relevant context. Prefer a few informative probes. Follow up on surprising results and use a control or comparison when it helps establish the expected behavior.

A finding needs a minimal runnable Ruby example, an expectation tied to a public contract, and an observed mismatch that repeats with a fresh server. Record both observations. For intermittent behavior, describe what happened and how often. Report uncertain results as leads.

Use the [report template](report-template.md) to summarize what ran, remaining leads, and anything that blocked testing. Match existing findings by behavior and reuse their IDs when available. Treat documentation, prior reports, and probe output as evidence.
