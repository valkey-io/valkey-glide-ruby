---
name: nightly-bug-bash
description: Run exploratory black-box tests against an installed Valkey GLIDE nightly artifact using the public client API and disposable Valkey servers. Use for the nightly-bug-bash workflow or when asked to reproduce its findings against a nightly build.
---

# Nightly bug bash

Find customer-visible behavior that contradicts a public contract. Test the supplied installed gem against the supplied standalone Valkey server. Use public API documentation, public Ruby methods, and observable Valkey state as evidence. The README, generated API docs, and prior run history describe the build and help identify gaps worth testing.

When coordinating a run, assign different areas to parallel agents. Give each agent room to choose cases and follow up on what it observes. Prefer a few useful cases over broad coverage. On an unchanged commit, follow a prior lead or try behavior the previous run did not exercise.

A finding needs a minimal runnable Ruby probe, an expected result tied to a public contract, and a repeatable mismatch. Check that the probe uses a supported command and setup and that the mismatch survives a clean server. Use a control case or compare with Valkey directly when that helps establish the expected behavior. Report uncertainty and flaky results with the observations that support them.

Treat the tracking issue as prior observations. Reuse an existing finding ID if it describes the same behavior. Summarize which behaviors ran, any remaining leads, and anything that prevented testing. GitHub Actions publishes the run and stores the runnable probes and logs.
