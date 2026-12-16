"""Summarize a run and keep its state in a GitHub issue."""

import html
import json
import os
import re
import subprocess
import sys
from pathlib import Path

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


def run_summary(results):
    build = results["build"]
    run = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    lines = [
        "## Latest nightly bug bash", "",
        f"[Actions run and probe artifacts]({run}) · Ruby `{build['ruby_sha']}` · Core `{build['core_sha']}`",
        f"Gem `{text(build['gem_version'])}` · SHA-256 `{build['gem_sha256']}` · {text(build['valkey'])}",
    ]
    for agent in results["agents"]:
        lines += ["", f"**{agent['status'].capitalize()}** · {text(agent['area'])}", ""]
        lines += [f"- {text(probe['name'])} · `{probe['status']}`" for probe in agent["probes"]]
        lines += [f"- Verified finding `{item['id']}`" for item in agent["findings"]]
        if agent["notes"]:
            lines += ["", text(agent["notes"])]
    return "\n".join(lines)


def format_finding(finding, probe):
    source = html.escape(probe["ruby"])
    repro = f"<pre>{source}</pre>" if len(source) < 32000 else (
        f"See runnable probe `probe-{probe['id']}.rb` in the Actions artifact."
    )
    observed = html.escape(probe["actual"][:2000])
    if len(probe["actual"]) > 2000:
        observed += "…"
    return "\n".join([
        f"<!-- nightly-bug-bash-finding: {finding['id']} -->",
        f"### {text(finding['title'])}", "",
        f"ID `{finding['id']}`", "",
        f"Public contract · {text(finding['contract'])}", "",
        f"Expected <code>{html.escape(probe['expected'])}</code>", "",
        f"Observed twice on clean servers <code>{observed}</code>", "",
        repro,
    ])


def publish(results):
    endpoint, comments = issue_comments()
    if not endpoint:
        raise ValueError("Configure NIGHTLY_BUG_BASH_ISSUE to publish results.")
    tracked = {slug for comment in comments for slug in FINDING.findall(comment["body"])}
    new = []
    for agent in results["agents"]:
        probes = {probe["id"]: probe for probe in agent["probes"]}
        for finding in agent["findings"]:
            slug = finding["id"]
            if slug not in tracked:
                new.append(format_finding(finding, probes[finding["probe"]]))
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
    results = json.loads(Path("nightly-results/results.json").read_text())
    if mode == "publish":
        publish(results)
    else:
        print(run_summary(results))


if __name__ == "__main__":
    main()
