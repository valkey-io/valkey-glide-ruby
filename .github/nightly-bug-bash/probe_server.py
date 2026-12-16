"""Expose the public documentation and isolated Ruby probe runner to Claude Code."""

import asyncio
import json
import subprocess
import sys
import uuid
from pathlib import Path

from mcp.server.fastmcp import FastMCP

MAX_PROBES = 8
IMAGE = "nightly-bug-bash"

def run_ruby(source):
    name = f"nightly-probe-{uuid.uuid4().hex}"
    command = [
        "docker", "run", "--rm", "--name", name, "--network", "none", "--read-only",
        "--tmpfs", "/tmp:rw,size=64m", "--cap-drop", "ALL",
        "--security-opt", "no-new-privileges", "--pids-limit", "96",
        "--memory", "384m", "--cpus", "1", "-i", IMAGE,
    ]
    try:
        proc = subprocess.run(
            command, input=source, capture_output=True, text=True, errors="replace", timeout=42,
        )
        return {"exit": proc.returncode, "stdout": proc.stdout, "stderr": proc.stderr}
    except subprocess.TimeoutExpired:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=10, check=False)
        return {"exit": 124, "stdout": "", "stderr": "Probe container timed out."}


def json_value(value):
    return json.dumps(value, sort_keys=True, allow_nan=False)


def observe(probe_id, name, source, expected):
    observations = [run_ruby(source)]
    actual = None
    first = observations[0]
    if first["exit"] == 0:
        try:
            actual = json_value(json.loads(first["stdout"]))
        except ValueError:
            status = "invalid-output"
        else:
            status = "pass" if actual == expected else "mismatch"
            if status == "mismatch":
                second = run_ruby(source)
                observations.append(second)
                try:
                    repeated = second["exit"] == 0 and json_value(json.loads(second["stdout"])) == actual
                except ValueError:
                    repeated = False
                status = "repeated-mismatch" if repeated else "unstable"
    else:
        status = "fixture-error" if first["exit"] in {70, 125, 126, 127} else "probe-error"
    return {
        "id": probe_id, "name": name[:160], "ruby": source, "expected": expected,
        "actual": actual, "status": status, "runs": observations,
    }


def find_docs(docs, query):
    if not isinstance(query, str) or not query.strip():
        raise ValueError("Provide a method or namespace substring.")
    matches = {name: doc[:1800] for name, doc in docs.items() if query.lower() in name.lower()}
    return {"matches": len(matches), "docs": dict(list(matches.items())[:6])}


def serve(workspace):
    docs = json.loads((workspace / "nightly-package/public-api.json").read_text())
    output = workspace / "nightly-results"
    server = FastMCP("nightly")

    @server.tool()
    def read_api(query: str) -> dict:
        """Find public Ruby API documentation by method or namespace substring."""
        return find_docs(docs, query)

    @server.tool()
    async def run_probe(name: str, ruby: str, expected_json: str) -> dict:
        """Run a Ruby script on a fresh standalone Valkey at 127.0.0.1:6379.

        Print one JSON value of the observation. Supply the expected value as JSON text.
        The runner repeats a mismatch on a new server and records both results.
        """
        if not name.strip() or not ruby.strip() or len(ruby) > 8000 or len(expected_json) > 2000:
            raise ValueError("Provide a name, at most 8000 Ruby characters, and at most 2000 JSON characters.")
        expected = json_value(json.loads(expected_json))
        for number in range(1, MAX_PROBES + 1):
            probe_id = f"{number:02d}"
            try:
                with (output / f"probe-{probe_id}.rb").open("x") as source:
                    source.write(ruby)
            except FileExistsError:
                continue
            result = await asyncio.to_thread(observe, probe_id, name, ruby, expected)
            metadata = output / f"probe-{probe_id}.tmp"
            metadata.write_text(json.dumps(result, indent=2))
            metadata.replace(metadata.with_suffix(".json"))
            return {
                **{key: result[key] for key in ("id", "name", "status", "expected", "actual")},
                "runs": [
                    {**run, "stdout": run["stdout"][:2000], "stderr": run["stderr"][:2000]}
                    for run in result["runs"]
                ],
            }
        raise ValueError(f"The run has used all {MAX_PROBES} probe slots.")

    server.run()


if __name__ == "__main__":
    serve(Path(sys.argv[1]))
