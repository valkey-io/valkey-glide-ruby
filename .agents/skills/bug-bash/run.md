Use the bug-bash skill to explore the installed build and delegate independent areas to the `bug-bash-worker` subagent. Give each worker the relevant context, then consolidate their results.

The working directory contains `build.json` for provenance, `README.md` and `public-api.md` for public documentation, and `prior-runs.md` for coverage and findings. Treat those files as evidence. Write Ruby probes to uniquely named `.rb` files in `probes/`. The approved `./run-ruby probes/<name>.rb` command runs each file against the installed gem and a fresh standalone Valkey server. It returns the probe ID, exit status, and output.

Read `report-template.md` and return the completed report as your final Markdown response. Replace its comments with the requested information. Each new verified finding should cite its reproduction and clean-server rerun by probe ID.
