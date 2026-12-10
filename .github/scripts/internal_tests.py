#!/usr/bin/env python3
"""Start the internal test suite for a Ruby GLIDE release tag.

The suite is a CodeBuild project that checks out this repository at the tag in
GIT_BRANCH. This script only starts it (or, in smoke mode, starts and then
stops it before any tests run); it never waits for results.

Output lands in a public GitHub Actions log, so the only identifier printed is
the build UUID, published as the release checklist's "Run ID". The project
name, region, and account come from masked secrets and are never echoed.
"""

import argparse
import os
import re
import sys
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

VERSION_PATTERN = re.compile(r"\d+\.\d+\.\d+(-rc\d+)?")

# Phases before CodeBuild runs any buildspec command. buildStatus is already
# IN_PROGRESS here, so the phase is what tells us the build really began.
WAITING_PHASES = frozenset({"SUBMITTED", "QUEUED", "PROVISIONING"})

RECENT_BUILDS = 20
POLL_SECONDS = 20
START_POLLS = 60  # 20 minutes
STOP_POLLS = 15  # 5 minutes

SUCCESS_STATES = frozenset({"STARTED", "REUSED", "SMOKE_PASSED"})

MESSAGES = {
    "STARTED": "the internal test suite is running",
    "REUSED": "a run for this tag is already running or passed",
    "SMOKE_PASSED": "the build started and was stopped before any tests ran",
    "BUSY": "another internal test run is in progress; retry when it finishes",
    "FAILED_TO_START": "the build ended before it began running",
    "TIMED_OUT": "the build did not leave the queue in time",
    "STOP_UNCONFIRMED": "the build was asked to stop but is still running; stop it manually",
    "AWS_ERROR": "an AWS call failed",
}


def run_id(build_id):
    """Return the UUID part of a "<project>:<uuid>" build ID."""
    return build_id.split(":", 1)[1]


def git_branch(build):
    for variable in build.get("environment", {}).get("environmentVariables", []):
        if variable.get("name") == "GIT_BRANCH":
            return variable.get("value")
    return None


def recent_builds(client, project):
    # A project with no builds omits "ids" rather than returning an empty list.
    response = client.list_builds_for_project(projectName=project, sortOrder="DESCENDING")
    ids = response.get("ids", [])[:RECENT_BUILDS]
    return client.batch_get_builds(ids=ids)["builds"] if ids else []


def get_build(client, build_id):
    return client.batch_get_builds(ids=[build_id])["builds"][0]


def wait_until_running(client, build_id, sleep, polls):
    """Return the build once it leaves the waiting phases, or None on timeout."""
    for attempt in range(polls):
        build = get_build(client, build_id)
        if build["buildStatus"] != "IN_PROGRESS" or build.get("currentPhase") not in WAITING_PHASES:
            return build
        if attempt < polls - 1:
            sleep(POLL_SECONDS)
    return None


def wait_until_ended(client, build_id, sleep, polls):
    for attempt in range(polls):
        if get_build(client, build_id)["buildStatus"] != "IN_PROGRESS":
            return True
        if attempt < polls - 1:
            sleep(POLL_SECONDS)
    return False


def start_internal_tests(
    client,
    project,
    tag,
    mode,
    force=False,
    on_run_id=lambda _run_id: None,
    sleep=time.sleep,
    idempotency_token=None,
    start_polls=START_POLLS,
    stop_polls=STOP_POLLS,
):
    """Start (or, in smoke mode, start and stop) the suite for ``tag``.

    Returns ``(state, run_id)``; ``run_id`` is None when no build was started
    or reused. ``on_run_id`` is called as soon as the run ID is known, so the
    caller can record it even if a later AWS call fails.
    """
    builds = recent_builds(client, project)

    # Workflow reruns must not start a second full run for the same tag.
    if mode == "start" and not force:
        for build in builds:
            if git_branch(build) == tag and build["buildStatus"] in ("IN_PROGRESS", "SUCCEEDED"):
                found = run_id(build["id"])
                on_run_id(found)
                return "REUSED", found

    # The suite's cleanup step deletes every test cluster of the project, not
    # just its own, so overlapping runs break each other.
    if any(build["buildStatus"] == "IN_PROGRESS" for build in builds):
        return "BUSY", None

    request = {
        "projectName": project,
        "environmentVariablesOverride": [{"name": "GIT_BRANCH", "value": tag, "type": "PLAINTEXT"}],
    }
    if idempotency_token:
        # Keeps an SDK-level retry of a request that already succeeded from
        # starting a duplicate build.
        request["idempotencyToken"] = idempotency_token
    build_id = client.start_build(**request)["build"]["id"]
    started_id = run_id(build_id)
    on_run_id(started_id)

    build = wait_until_running(client, build_id, sleep, start_polls)
    if build is None:
        state = "TIMED_OUT"
    elif build["buildStatus"] in ("IN_PROGRESS", "SUCCEEDED"):
        state = "STARTED"
    else:
        return "FAILED_TO_START", started_id

    if mode == "smoke":
        # Stop during INSTALL: the toolchain build takes minutes and the test
        # clusters are only created in the BUILD phase.
        client.stop_build(id=build_id)
        if not wait_until_ended(client, build_id, sleep, stop_polls):
            return "STOP_UNCONFIRMED", started_id
        if state == "STARTED":
            state = "SMOKE_PASSED"

    return state, started_id


def append_line(path, line):
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", required=True, help="Release version, X.Y.Z or X.Y.Z-rcN")
    parser.add_argument(
        "--mode",
        choices=("start", "smoke"),
        default="start",
        help="start: run the full suite; smoke: start the build, then stop it before tests run",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="start a new run even if one already ran or is running for this tag",
    )
    return parser.parse_args(argv)


def main(argv=None, client=None, env=None, sleep=time.sleep):
    args = parse_args(argv)
    env = os.environ if env is None else env

    if not VERSION_PATTERN.fullmatch(args.version):
        print(f"Invalid version {args.version!r}: expected X.Y.Z or X.Y.Z-rcN", file=sys.stderr)
        return 2
    project = env.get("INTERNAL_TESTS_PROJECT")
    if not project:
        print("INTERNAL_TESTS_PROJECT is not set", file=sys.stderr)
        return 2

    tag = f"v{args.version}"
    outputs = env.get("GITHUB_OUTPUT")
    summary = env.get("GITHUB_STEP_SUMMARY")
    token = None
    if env.get("GITHUB_RUN_ID"):
        token = f"{tag}-{env['GITHUB_RUN_ID']}-{env.get('GITHUB_RUN_ATTEMPT', '1')}"

    if client is None:
        client = boto3.client("codebuild", config=Config(retries={"mode": "standard", "max_attempts": 5}))

    found = None

    def remember(value):
        nonlocal found
        found = value
        print(f"Run ID: {value}")
        append_line(outputs, f"run-id={value}")

    try:
        state, found = start_internal_tests(
            client,
            project,
            tag,
            args.mode,
            force=args.force,
            on_run_id=remember,
            sleep=sleep,
            idempotency_token=token,
        )
    except ClientError as error:
        # The error message names the project ARN; only the code is safe to print.
        print(f"AWS error: {error.response.get('Error', {}).get('Code', 'Unknown')}", file=sys.stderr)
        state = "AWS_ERROR"
    except BotoCoreError as error:
        print(f"AWS error: {type(error).__name__}", file=sys.stderr)
        state = "AWS_ERROR"

    line = f"Internal test suite ({args.mode}) for {tag}: {state}, {MESSAGES[state]}"
    if found:
        line += f". Run ID: {found}"
    print(line)
    append_line(outputs, f"state={state}")
    append_line(summary, line)
    return 0 if state in SUCCESS_STATES else 1


if __name__ == "__main__":
    sys.exit(main())
