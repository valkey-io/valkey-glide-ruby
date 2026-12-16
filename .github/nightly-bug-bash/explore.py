"""Launch the Claude Code orchestrator and assemble the recorded evidence."""

import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

def orchestrate(workspace, package):
    harness = workspace / ".github/nightly-bug-bash"
    model = os.environ["BEDROCK_MODEL_ID"]
    with tempfile.TemporaryDirectory(prefix="nightly-bug-bash-") as directory:
        session = Path(directory)
        context = session / "context.md"
        context.write_text("\n\n".join([
            (harness / "run.md").read_text(),
            "<build>\n" + (package / "build.json").read_text() + "\n</build>",
            "<public_readme>\n" + (package / "README.md").read_text() + "\n</public_readme>",
            "<prior_runs>\n" + (workspace / "nightly-context.txt").read_text() + "\n</prior_runs>",
        ]))
        definitions = json.loads((harness / "agents.json").read_text())
        for agent in definitions.values():
            agent["prompt"] = (workspace / agent.pop("promptFile")).read_text()
        agents = session / "agents.json"
        agents.write_text(json.dumps(definitions))
        tools = definitions["nightly-coordinator"]["tools"]
        mcp = session / "mcp.json"
        mcp.write_text(json.dumps({"mcpServers": {"nightly": {
            "type": "stdio",
            "command": sys.executable,
            "args": [str(harness / "probe_server.py"), str(workspace)],
        }}}))
        with context.open() as prompt:
            return subprocess.run([
                "claude", "--print", "--restricted", "--no-session-persistence",
                "--permission-prompts", "none", "--permission-mode", "dontAsk",
                "--model", model, "--max-turns", "12",
                "--max-budget-usd", "5", "--output-format", "json",
                "--json-schema", (harness / "findings.schema.json").read_text(),
                "--agent", "nightly-coordinator", "--agents", str(agents),
                "--tools", "Agent,StructuredOutput", "--allowedTools", ",".join(tools),
                "--strict-mcp-config", "--mcp-config", str(mcp),
            ], cwd=session, stdin=prompt, capture_output=True, text=True, timeout=1000,
                env={
                    **os.environ,
                    "CLAUDE_CONFIG_DIR": str(session / "claude-config"),
                    "CLAUDE_CODE_SUBAGENT_MODEL": model,
                    "CLAUDE_CODE_SUBAGENT_MODEL_FORCE": "1",
                })


def validated_findings(findings, probes):
    repeated = {probe["id"] for probe in probes if probe["status"] == "repeated-mismatch"}
    verified = []
    ids = set()
    for item in findings:
        slug = item["id"]
        if (item["probe"] not in repeated
                or not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", slug)
                or len(slug) > 80 or slug in ids
                or not item["title"].strip() or not item["contract"].strip()):
            raise ValueError("Each finding needs a unique slug, title, public contract, and repeated mismatch.")
        repeated.remove(item["probe"])
        ids.add(slug)
        verified.append({
            "id": slug, "probe": item["probe"],
            "title": item["title"][:160], "contract": item["contract"][:1500],
        })
    return verified


def main():
    workspace = Path.cwd()
    package = workspace / "nightly-package"
    output = workspace / "nightly-results"
    output.mkdir(exist_ok=True)
    build = json.loads((package / "build.json").read_text())
    status, notes, findings = "incomplete", "", []
    try:
        response = orchestrate(workspace, package)
        (output / "claude.log").write_text(response.stderr)
        probes = [json.loads(path.read_text()) for path in sorted(output.glob("probe-*.json"))]
        if response.returncode:
            (output / "claude-result.json").write_text(response.stdout)
            raise ValueError(f"Claude Code exited with status {response.returncode}. See the Claude artifacts.")
        result = json.loads(response.stdout)["structured_output"]
        findings = validated_findings(result["findings"], probes)
        notes = result["notes"][:2000]
        if any(probe["status"] in {"pass", "repeated-mismatch", "unstable"} for probe in probes):
            status = "complete"
        else:
            notes = f"No probe produced a usable observation. {notes}"
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError) as error:
        probes = [json.loads(path.read_text()) for path in sorted(output.glob("probe-*.json"))]
        notes = f"Orchestrator interrupted: {error}"[:1000]
    report = {"area": "Public Ruby API exploration", "status": status, "probes": probes,
              "findings": findings, "notes": notes}
    (output / "results.json").write_text(json.dumps({"build": build, "agents": [report]}, indent=2))
    print(f"{status}: {len(probes)} probes, {len(findings)} verified findings")
    return 0 if status == "complete" else 1


if __name__ == "__main__":
    raise SystemExit(main())
