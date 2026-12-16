"""Summarize a run and keep its state in a GitHub issue."""

import html
import json
import os
import re
import subprocess
import sys
from pathlib import Path

OUTPUT = Path("nightly-results")
STATE = "<!-- nightly-bug-bash-state -->"
FINDING = re.compile(r"<!-- nightly-bug-bash-finding: ([a-z0-9-]+) -->")


def api(endpoint, method="GET", body=None):
    args = ["gh", "api", endpoint, "--method", method]
    if endpoint.endswith("?per_page=100"):
        args += ["--paginate", "--slurp"]
    if body is not None:
        args += ["--input", "-"]
    reply = subprocess.run(
        args, input=json.dumps({"body": body}) if body is not None else None,
        text=True, stdout=subprocess.PIPE, timeout=90, check=True,
    )
    return json.loads(reply.stdout)


def issue_comments():
    issue = os.environ.get("TRACKING_ISSUE", "")
    if not issue:
        return "", []
    if not re.fullmatch(r"[1-9][0-9]*", issue):
        raise ValueError("NIGHTLY_BUG_BASH_ISSUE must be a GitHub issue number.")
    endpoint = f"repos/{os.environ['GITHUB_REPOSITORY']}/issues/{issue}/comments"
    pages = api(endpoint + "?per_page=100")
    return endpoint, [
        comment for page in pages for comment in page
        if (comment.get("user") or {}).get("login") == "github-actions[bot]"
    ]


def text(value):
    return html.escape(" ".join(str(value).split())).replace("@", "&#64;")


def state_comment(comments):
    return next((item for item in comments if item["body"].startswith(STATE)), None)


def collect():
    probes = [json.loads(path.read_text()) for path in sorted(OUTPUT.glob("probe-*.json"))]
    result = {
        "build": json.loads((OUTPUT / "build.json").read_text()),
        "status": "incomplete", "probes": probes, "findings": [],
        "notes": "Claude Code returned no structured report. See claude.log and claude.json.",
    }
    try:
        reply = json.loads((OUTPUT / "claude.json").read_text())
    except (FileNotFoundError, ValueError):
        return result
    report = reply.get("structured_output")
    if reply.get("is_error") or not report:
        return result

    evidence = {probe["id"] for probe in probes if probe["exit"] not in {70, 124, 125, 126, 127}}
    for finding in report["findings"]:
        citations = {finding["repro"], finding["rerun"]}
        if len(citations) != 2 or not citations <= evidence:
            continue
        if re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", finding["id"]) and len(finding["id"]) <= 80:
            result["findings"].append(finding)
    result["notes"] = report["notes"][:2000]
    if evidence:
        result["status"] = "complete"
    else:
        result["notes"] = f"No probe produced a usable observation. {result['notes']}"
    return result


def run_summary(results):
    build = results["build"]
    run = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    lines = [
        "## Latest nightly bug bash", "",
        f"[Actions run and probe artifacts]({run}) · Ruby `{build['ruby_sha']}` · Core `{build['core_sha']}`",
        f"Gem `{text(build['gem_version'])}` · SHA-256 `{build['gem_sha256']}` · {text(build['valkey'])}",
    ]
    lines += ["", f"**{results['status'].capitalize()}**", ""]
    lines += [f"- {text(probe['name'])} · exit `{probe['exit']}`" for probe in results["probes"]]
    lines += [f"- Verified finding `{item['id']}`" for item in results["findings"]]
    if results["notes"]:
        lines += ["", text(results["notes"])]
    return "\n".join(lines)


def format_finding(finding):
    probe = finding["repro"]
    source = html.escape((OUTPUT / f"probe-{probe}.rb").read_text())
    repro = f"<pre>{source}</pre>" if len(source) < 32000 else (
        f"See runnable probe `probe-{probe}.rb` in the Actions artifact."
    )
    return "\n".join([
        f"<!-- nightly-bug-bash-finding: {finding['id']} -->",
        f"### {text(finding['title'][:160])}", "",
        f"ID `{finding['id']}`", "",
        f"Public contract · {text(finding['contract'][:1500])}", "",
        f"Expected · {text(finding['expected'][:2000])}", "",
        f"Observed · {text(finding['observed'][:2000])}", "",
        f"Evidence · probes `{probe}` and `{finding['rerun']}`", "",
        repro,
    ])


def publish(results):
    endpoint, comments = issue_comments()
    if not endpoint:
        raise ValueError("Configure NIGHTLY_BUG_BASH_ISSUE to publish results.")
    tracked = {slug for comment in comments for slug in FINDING.findall(comment["body"])}
    new = []
    for finding in results["findings"]:
        slug = finding["id"]
        if slug not in tracked:
            new.append(format_finding(finding))
            tracked.add(slug)
    summary = run_summary(results)
    header = "## New verified findings\n\n" + summary.splitlines()[2]
    batch = header
    for item in new:
        if len(batch) + len(item) > 60000:
            api(endpoint, "POST", batch)
            batch = header
        batch += "\n\n" + item
    if batch != header:
        api(endpoint, "POST", batch)
    body = f"{STATE}\n{summary}"
    existing = state_comment(comments)
    if existing:
        if existing["body"] != body:
            endpoint = f"repos/{os.environ['GITHUB_REPOSITORY']}/issues/comments/{existing['id']}"
            api(endpoint, "PATCH", body)
    else:
        api(endpoint, "POST", body)


def main():
    mode = sys.argv[1]
    if mode == "context":
        _, comments = issue_comments()
        recent = state_comment(comments)
        findings = [
            comment["body"] for comment in comments if FINDING.search(comment["body"])
        ]
        print(recent["body"] if recent else "No previous nightly run.")
        print("\n".join(body[:2800] for body in findings[-6:]))
        return
    if mode == "publish":
        publish(json.loads((OUTPUT / "results.json").read_text()))
        return
    results = collect()
    (OUTPUT / "results.json").write_text(json.dumps(results, indent=2))
    print(run_summary(results))
    return 0 if results["status"] == "complete" else 1


if __name__ == "__main__":
    raise SystemExit(main())
