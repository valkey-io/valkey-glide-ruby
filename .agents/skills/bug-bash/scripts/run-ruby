#!/usr/bin/env python3
"""Run Ruby probes in disposable containers and save the observations."""

import json
import os
import shlex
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
            command, input=source, capture_output=True, text=True, errors="replace", timeout=42,
        )
        return {"exit": process.returncode, "stdout": process.stdout, "stderr": process.stderr}
    except subprocess.TimeoutExpired:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=10, check=False)
        return {"exit": 124, "stdout": "", "stderr": "Probe container timed out."}


def authorize_bash():
    try:
        tool_input = json.load(sys.stdin)["tool_input"]
        args = shlex.split(tool_input["command"])
    except (KeyError, TypeError, ValueError):
        args = []
    if len(args) != 3 or args[0] != "./run-ruby" or any("\x00" in arg for arg in args):
        print("Use ./run-ruby 'probe name' 'Ruby source'.", file=sys.stderr)
        return 2

    # Requote the parsed arguments so shell substitutions are passed as literal data.
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "allow",
        "updatedInput": {**tool_input, "command": shlex.join(args)},
    }}))
    return 0


def main(args):
    if args == ["--authorize-bash"]:
        return authorize_bash()
    if len(args) != 2:
        print("Usage: ./run-ruby 'probe name' 'Ruby source'", file=sys.stderr)
        return 2
    name, source = args
    if not name.strip() or not source.strip() or len(source) > 8000:
        print("Provide a name and at most 8000 Ruby characters.", file=sys.stderr)
        return 2

    output = Path(os.environ["BUG_BASH_RESULTS"])
    probe_id = uuid.uuid4().hex[:12]
    (output / f"probe-{probe_id}.rb").write_text(source)
    result = {"id": probe_id, "name": name[:160], **execute(source, probe_id)}
    metadata = output / f"probe-{probe_id}.tmp"
    metadata.write_text(json.dumps(result, indent=2))
    metadata.replace(metadata.with_suffix(".json"))
    print(json.dumps({**result, "stdout": result["stdout"][:2000], "stderr": result["stderr"][:2000]}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
