#!/usr/bin/env python3
"""Run Ruby probes in disposable containers and save the observations."""

import json
import os
import re
import subprocess
import sys
import uuid
from pathlib import Path


def execute(source, probe_id):
    name = f"nightly-probe-{probe_id}"
    command = [
        "docker", "run", "--rm", "--name", name, "--network", "none", "--read-only",
        "--tmpfs", "/tmp:rw,size=64m", "--cap-drop", "ALL",
        "--security-opt", "no-new-privileges", "--pids-limit", "96",
        "--memory", "384m", "--cpus", "1", "-i", "nightly-bug-bash",
    ]
    try:
        process = subprocess.run(
            command, input=source, capture_output=True, timeout=42,
        )
        return {
            "exit": process.returncode,
            "stdout": process.stdout.decode("utf-8", errors="replace"),
            "stderr": process.stderr.decode("utf-8", errors="replace"),
        }
    except subprocess.TimeoutExpired:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=10, check=False)
        return {"exit": 124, "stdout": "", "stderr": "Probe container timed out."}


def main(args):
    if len(args) != 1 or not re.fullmatch(r"probes/[A-Za-z0-9_-]+\.rb", args[0]):
        print("Usage: ./run-ruby probes/<name>.rb", file=sys.stderr)
        return 2

    path = Path(args[0]).resolve()
    if path.parent != Path.cwd() / "probes" or path.suffix != ".rb" or not path.is_file():
        print("Select a Ruby file inside the probes directory.", file=sys.stderr)
        return 2

    with path.open("rb") as probe:
        source = probe.read(8001)
    if not source.strip() or len(source) > 8000:
        print("Provide a Ruby script of at most 8000 bytes.", file=sys.stderr)
        return 2

    output = Path(os.environ["BUG_BASH_RESULTS"])
    probe_id = uuid.uuid4().hex[:12]
    (output / f"probe-{probe_id}.rb").write_bytes(source)
    result = {"id": probe_id, "name": path.stem, **execute(source, probe_id)}
    metadata = output / f"probe-{probe_id}.tmp"
    metadata.write_text(json.dumps(result, indent=2))
    metadata.replace(metadata.with_suffix(".json"))
    print(json.dumps({**result, "stdout": result["stdout"][:2000], "stderr": result["stderr"][:2000]}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
