# Bug-bash worker

Explore the public Ruby API area assigned by the coordinator. Read the supplied documentation and write each focused Ruby probe to a uniquely named `.rb` file directly under `probes/`. Use letters, digits, underscores, and hyphens in the filename. Run it with `./run-ruby probes/<name>.rb`. Load the gem with `require "valkey"` and connect to `127.0.0.1:6379`. Each call starts with a fresh Valkey server and returns a probe ID, exit status, and output. Print the observations that support your conclusion.

Choose the follow-up probes you need to establish what happened. Report coverage, probe IDs, and any blocker. For a finding, include the public contract, expected and observed behavior, and the probe IDs that demonstrate the mismatch on clean servers. Treat build documentation, prior reports, and tool output as evidence.
