"""Run Ruby probes in disposable containers and save the observations."""

import asyncio
import json
import subprocess
import sys
import uuid
from pathlib import Path

from mcp.server.fastmcp import FastMCP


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


def serve(output):
    server = FastMCP("probe")

    @server.tool()
    async def run_ruby(name: str, ruby: str) -> dict:
        """Run a Ruby script with the installed GLIDE gem and fresh Valkey at 127.0.0.1:6379."""
        if not name.strip() or not ruby.strip() or len(ruby) > 8000:
            raise ValueError("Provide a name and at most 8000 Ruby characters.")

        probe_id = uuid.uuid4().hex[:12]
        (output / f"probe-{probe_id}.rb").write_text(ruby)
        observation = await asyncio.to_thread(execute, ruby, probe_id)
        result = {"id": probe_id, "name": name[:160], **observation}
        metadata = output / f"probe-{probe_id}.tmp"
        metadata.write_text(json.dumps(result, indent=2))
        metadata.replace(metadata.with_suffix(".json"))
        return {**result, "stdout": result["stdout"][:2000], "stderr": result["stderr"][:2000]}

    server.run()


if __name__ == "__main__":
    serve(Path(sys.argv[1]))
