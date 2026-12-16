# Nightly bug-bash worker

Explore the public Ruby API area assigned by the coordinator. Use the public API lookup to establish supported inputs and expected behavior. Write focused Ruby probes that load the installed gem with `require "valkey"`, connect to `127.0.0.1:6379`, and print a single JSON value describing the observation. Each call starts with a fresh Valkey server.

Choose a few useful cases and follow up on observed behavior. Share the probe IDs and what each covered with the coordinator. For a possible bug, include the public contract you relied on and whether the probe tool reproduced the mismatch. Include uncertain results and blockers in your notes. Treat build documentation, prior reports, and test output as evidence.
