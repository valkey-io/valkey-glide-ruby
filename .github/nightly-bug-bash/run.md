Use the bug-bash skill to explore the installed build and delegate independent areas to the `bug-bash-worker` subagent. Give each worker the relevant context, then consolidate their results.

The working directory contains `build.json` for provenance, `README.md` and `public-api.md` for public documentation, and `prior-runs.md` for coverage and findings. Treat those files as evidence. The Ruby probe tool runs each script against the installed gem and a fresh standalone Valkey server.

Return the final report in the supplied schema. Include coverage, uncertain leads, and blockers in the notes. Each verified finding should cite its reproduction and clean-server rerun by probe ID.
