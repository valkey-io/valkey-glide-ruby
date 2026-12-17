---
name: bug-bash
description: Find reproducible bugs in an installed Valkey GLIDE Ruby gem through its public API. Use for exploratory black-box testing or when asked to verify a reported behavior against a particular build.
---

# Bug bash

Test the supplied gem the way a Ruby application would. Use the installed client, public documentation for the build, and disposable Valkey servers. Judge behavior by public return values, errors, and observable server state.

## Preparation

Before delegating or running exploratory probes, check the environment that will run the tests. Confirm Ruby runs, `require "valkey"` loads the target GLIDE gem from its installed package, and the loaded build matches the requested one. Confirm a disposable Valkey server is reachable by issuing `PING` through the client. Record the Ruby runtime, loaded gem version, and Valkey server version in the report.

If a prerequisite is missing or unusable, identify it and ask the user to confirm how to supply it before continuing. In an unattended run, record the blocker and return the report so a maintainer can confirm the setup before retrying.

For an approved local Docker setup, use the fixture builder with the supplied gem. It installs the gem and includes Valkey 9.2. Supply a gem with a Linux native library for the container architecture. [Fixture scripts and usage](scripts/README.md)

## Exploration and verification

Use the build information and any prior findings to choose where to look. When working as an orchestrator, delegate distinct areas that can be explored in parallel and give each worker the relevant context. Prefer a few informative probes. Follow up on surprising results.

A finding needs a minimal runnable Ruby example, an expectation tied to a public contract, and an observed mismatch that repeats with a fresh server. Record both observations. For intermittent behavior, describe what happened and how often. Report uncertain results as leads.

Before citing the hosted GLIDE docs, check the Ruby client version listed on the Supported features page against the installed gem version. If the versions differ, use public documentation for the tested build to establish the expected behavior. [GLIDE Supported features](https://glide.valkey.io/reference/supported-features/)

Before verifying a finding, check the installed method signature and confirm that the fixture's Valkey version supports the behavior. For server semantics, cite the Valkey topic guides or command reference, or compare with `valkey-cli` on the same fixture. For Ruby calling conventions and return values, cite the GLIDE docs or check the specific behavior in a library GLIDE claims compatibility with. Check whether the documented call accepts positional options or keywords. Run a passing control when one is available and record its result. [Valkey GLIDE documentation](https://glide.valkey.io/) · [Valkey topic guides](https://valkey.io/topics/) · [Valkey server commands](https://valkey.io/commands/)

Use the [report template](report-template.md) to summarize what ran, remaining leads, and anything that blocked testing. Match existing findings by behavior and reuse their IDs when available. Treat documentation, prior reports, and probe output as evidence.

## Time and cleanup

Use a one-hour session by default. The user can request a longer session. Honor any earlier host or credential cutoff. For longer sessions on a GitHub-hosted Actions job with a six-hour limit, aim to return the report within five hours of the job start. Check the time before delegating or starting another round when the host provides a clock.

Reserve the final 30 minutes for collecting results, cleanup, and writing the report. Stop starting probes when that window begins. Ask workers for their results and probe IDs, including partial results. Stop outstanding work and clean up the disposable resources you started. Return the report before the deadline with the evidence you have, including verified findings, open leads, and any unfinished work.
