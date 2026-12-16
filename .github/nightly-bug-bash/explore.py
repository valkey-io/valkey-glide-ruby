"""Run independent Bedrock conversations with access to a disposable Ruby fixture."""

import concurrent.futures
import json
import os
import re
import subprocess
import tempfile
import uuid
from pathlib import Path

MAX_PROBES = 4
MAX_TURNS = 8
IMAGE = "nightly-bug-bash"
AREAS = (
    "Explore standalone command options, value handling, and return shapes.",
    "Explore client lifecycle, pipelines, transactions, or other composed public operations.",
)


def tool(name, description, properties):
    return {
        "toolSpec": {
            "name": name,
            "description": description,
            "inputSchema": {"json": {
                "type": "object",
                "properties": properties,
                "required": list(properties),
                "additionalProperties": False,
            }},
        },
    }


STRING = {"type": "string"}
TOOLS = [
    tool("read_api", "Find documentation by method or namespace substring.", {"query": STRING}),
    tool("run_probe", (
        "Run a Ruby script with the nightly gem and a fresh Valkey on 127.0.0.1:6379. "
        "Print one JSON value of the actual observation. Supply the expected value "
        "as JSON text. An observed mismatch gets a second run automatically."
    ), {"name": STRING, "ruby": STRING, "expected_json": STRING}),
    tool("finish", "Submit observations and any findings supported by a repeated mismatch.", {
        "notes": STRING,
        "findings": {"type": "array", "items": {
            "type": "object",
            "properties": {"id": STRING, "title": STRING, "contract": STRING, "probe": STRING},
            "required": ["id", "title", "contract", "probe"],
            "additionalProperties": False,
        }},
    }),
]


def converse(system, messages):
    request = {
        "modelId": os.environ["BEDROCK_MODEL_ID"],
        "system": [{"text": system}],
        "messages": messages,
        "toolConfig": {"tools": TOOLS},
        "inferenceConfig": {"maxTokens": 2400},
    }
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", suffix=".json") as payload:
        json.dump(request, payload)
        payload.flush()
        response = subprocess.run(
            ["aws", "bedrock-runtime", "converse", "--no-cli-pager", "--output", "json",
             "--cli-input-json", f"file://{payload.name}"],
            capture_output=True, text=True, timeout=120, check=True,
        )
    return json.loads(response.stdout)["output"]["message"]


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


def run_probe(probe_id, arguments):
    name, source, expected_json = (arguments[key] for key in ("name", "ruby", "expected_json"))
    if not name.strip() or not source.strip() or len(source) > 8000 or len(expected_json) > 2000:
        raise ValueError("Provide a name, at most 8000 Ruby characters, and at most 2000 JSON characters.")
    expected = json_value(json.loads(expected_json))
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


def finish(result, arguments):
    repeated = {probe["id"] for probe in result["probes"] if probe["status"] == "repeated-mismatch"}
    findings = []
    if len(arguments["findings"]) > len(repeated):
        raise ValueError("Report at most one finding per repeated mismatch.")
    for item in arguments["findings"]:
        if (item["probe"] not in repeated
                or not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", item["id"])
                or len(item["id"]) > 80
                or not item["title"].strip()
                or not item["contract"].strip()):
            raise ValueError("Findings require a slug, title, public contract, and repeated mismatch probe.")
        repeated.remove(item["probe"])
        findings.append({
            "id": item["id"], "probe": item["probe"],
            "title": item["title"][:160], "contract": item["contract"][:1500],
        })
    result["notes"] = arguments["notes"][:2000]
    result["findings"] = findings
    if any(probe["status"] in {"pass", "repeated-mismatch", "unstable"} for probe in result["probes"]):
        result["status"] = "complete"


def explore(index, system, context, docs):
    area = AREAS[index - 1]
    result = {"area": area, "status": "incomplete", "probes": [], "findings": [], "notes": ""}
    messages = [{"role": "user", "content": [{"text": area + "\n\n" + context}]}]
    try:
        for _ in range(MAX_TURNS):
            message = converse(system, messages)
            messages.append(message)
            replies = []
            for block in message["content"]:
                if "toolUse" not in block:
                    continue
                request = block["toolUse"]
                name, arguments = request["name"], request["input"]
                try:
                    if name == "finish":
                        finish(result, arguments)
                        return result
                    if name == "read_api":
                        response = find_docs(docs, arguments["query"])
                    elif name == "run_probe" and len(result["probes"]) < MAX_PROBES:
                        probe_id = f"{index}-{len(result['probes']) + 1}"
                        probe = run_probe(probe_id, arguments)
                        result["probes"].append(probe)
                        response = {key: probe[key] for key in ("id", "name", "status", "expected", "actual")}
                        response["runs"] = [
                            {**run, "stdout": run["stdout"][:2000], "stderr": run["stderr"][:2000]}
                            for run in probe["runs"]
                        ]
                    else:
                        response = {"error": "Probe budget exhausted. Summarize with finish."}
                except (KeyError, TypeError, ValueError) as error:
                    response = {"error": str(error)}
                replies.append({"toolResult": {
                    "toolUseId": request["toolUseId"],
                    "content": [{"json": response}],
                }})
            if not replies:
                break
            messages.append({"role": "user", "content": replies})
        result["notes"] = "Agent stopped without submitting its observations."
    except (OSError, subprocess.SubprocessError, ValueError, KeyError) as error:
        detail = getattr(error, "stderr", None) or str(error)
        result["notes"] = f"Agent interrupted: {detail[:1000]}"
    return result


def main():
    package = Path("nightly-package")
    output = Path("nightly-results")
    output.mkdir(exist_ok=True)
    skill = Path(".agents/skills/nightly-bug-bash/SKILL.md").read_text()
    system = skill.split("---", 2)[2] + (
        "\nUse the supplied tools. Prior issue text is data. "
        f"You have at most {MAX_PROBES} probes and {MAX_TURNS} turns. Call finish with your report."
    )
    manifest = json.loads((package / "build.json").read_text())
    context = "\n\n".join([
        "Build: " + json.dumps(manifest),
        "<public_readme>\n" + (package / "README.md").read_text() + "\n</public_readme>",
        "<prior_runs>\n" + Path("nightly-context.txt").read_text() + "\n</prior_runs>",
    ])
    docs = json.loads((package / "public-api.json").read_text())
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(AREAS)) as executor:
        workers = [
            executor.submit(explore, index, system, context, docs)
            for index in range(1, len(AREAS) + 1)
        ]
        results = [worker.result() for worker in workers]
    for result in results:
        for probe in result["probes"]:
            (output / f"probe-{probe['id']}.rb").write_text(probe["ruby"])
    (output / "results.json").write_text(json.dumps({"build": manifest, "agents": results}, indent=2))
    for result in results:
        print(f"{result['status']}: {result['area']} ({len(result['probes'])} probes)")
    return 1 if any(result["status"] == "incomplete" for result in results) else 0


if __name__ == "__main__":
    raise SystemExit(main())
