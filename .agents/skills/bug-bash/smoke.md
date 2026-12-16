This is a one-probe wiring test. Verify that Claude can read the staged inputs, delegate to a worker, run Ruby through the probe tool, and return the Markdown report. Read `build.json`, `prior-runs.md`, and `report-template.md`.

Delegate one task to `bug-bash-worker`. Ask the worker to look up the public SET or GET documentation and call the Ruby probe tool once. The script should load `valkey`, connect to `127.0.0.1:6379`, set a key, read it back, and assert that the value matches. Print exactly `bug-bash smoke ok` after the assertion passes. Have the worker return the probe ID and outcome.

Stop after the single probe. Return a concise report using the template and include the exact probe ID. Report any failed connection or blocker and finish.
