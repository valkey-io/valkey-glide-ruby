#!/usr/bin/env python3
"""Start a resp-bench performance or stability run for a published Ruby GLIDE version.

Invokes the resp-bench release dispatcher Lambda to start a run, then polls its
status until the benchmark has started (or failed to). It never waits for
results; engineers review the report separately.

Output lands in a public GitHub Actions log. The run ID is masked, and the
function, region and account come from masked secrets and are never printed.
"""

import argparse
import json
import os
import re
import sys
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

VERSION_PATTERN = re.compile(r"(\d+\.\d+\.\d+)(?:-(rc\d+))?")
MODES = ("performance", "stability", "performance-smoke")

POLL_SECONDS = 30
START_POLLS = 100  # 50 minutes; the benchmark's readiness gate allows 45

WAITING_STATES = frozenset({"DISPATCHED", "PROVISIONING"})
SUCCESS_STATES = frozenset({"STARTED", "COMPLETED"})

MESSAGES = {
    "STARTED": "the benchmark passed its readiness gate and is running",
    "COMPLETED": "the benchmark already finished successfully",
    "FAILED": "the benchmark failed",
    "DISPATCH_FAILED": "the dispatcher could not start the benchmark",
    "TIMED_OUT": "the benchmark did not start in time",
    "REJECTED": "the dispatcher rejected the request",
    "AWS_ERROR": "an AWS call failed",
}


class DispatcherError(Exception):
    """Raised when the dispatcher returns a function error or a validation error."""


def gem_version(version):
    """Convert a release version (X.Y.Z or X.Y.Z-rcN) to its RubyGems form."""
    base_version, prerelease = VERSION_PATTERN.fullmatch(version).groups()
    return f"{base_version}.pre.{prerelease}" if prerelease else base_version


def invoke(client, function, payload):
    """Invoke the dispatcher and return its decoded response."""
    response = client.invoke(FunctionName=function, Payload=json.dumps(payload).encode("utf-8"))
    body = json.loads(response["Payload"].read() or b"{}")
    if response.get("FunctionError"):
        raise DispatcherError(body.get("errorType", "function error"))
    if "error" in body:
        raise DispatcherError(body["error"])
    return body


def wait_until_started(client, function, run_id, sleep, polls):
    """Poll status until the run leaves the waiting states; return the final state."""
    for attempt in range(polls):
        state = invoke(client, function, {"operation": "status", "run_id": run_id})["state"]
        if state not in WAITING_STATES:
            return state
        if attempt < polls - 1:
            sleep(POLL_SECONDS)
    return "TIMED_OUT"


def start_benchmark(client, function, version, mode, prefix="", on_run_id=lambda _run_id: None, sleep=time.sleep, polls=START_POLLS):
    """Dispatch a run and wait for it to start. Returns the final state."""
    payload = {"operation": "dispatch", "gem_version": gem_version(version), "mode": mode}
    if prefix:
        payload["prefix"] = prefix
    dispatched = invoke(client, function, payload)
    on_run_id(dispatched["run_id"])
    if dispatched["state"] == "DISPATCH_FAILED":
        return "DISPATCH_FAILED"
    return wait_until_started(client, function, dispatched["run_id"], sleep, polls)


def append_line(path, line):
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", required=True, help="Release version, X.Y.Z or X.Y.Z-rcN")
    parser.add_argument("--mode", choices=MODES, default="performance", help="dispatcher run mode")
    parser.add_argument("--prefix", default="", help="optional label added to the run ID")
    return parser.parse_args(argv)


def main(argv=None, client=None, env=None, sleep=time.sleep):
    args = parse_args(argv)
    env = os.environ if env is None else env

    if not VERSION_PATTERN.fullmatch(args.version):
        print(f"Invalid version {args.version!r}: expected X.Y.Z or X.Y.Z-rcN", file=sys.stderr)
        return 2
    function = env.get("RESP_BENCH_FUNCTION")
    if not function:
        print("RESP_BENCH_FUNCTION is not set", file=sys.stderr)
        return 2

    if client is None:
        client = boto3.client("lambda", config=Config(retries={"mode": "standard", "max_attempts": 5}))

    def mask(run_id):
        print(f"::add-mask::{run_id}")

    try:
        state = start_benchmark(client, function, args.version, args.mode, args.prefix, on_run_id=mask, sleep=sleep)
    except DispatcherError as error:
        print(f"Dispatcher error: {error}", file=sys.stderr)
        state = "REJECTED"
    except ClientError as error:
        # The error message names the function ARN; only the code is safe to print.
        print(f"AWS error: {error.response.get('Error', {}).get('Code', 'Unknown')}", file=sys.stderr)
        state = "AWS_ERROR"
    except BotoCoreError as error:
        print(f"AWS error: {type(error).__name__}", file=sys.stderr)
        state = "AWS_ERROR"

    line = f"resp-bench {args.mode} for valkey-glide-rb {gem_version(args.version)}: {state}, {MESSAGES[state]}"
    print(line)
    append_line(env.get("GITHUB_OUTPUT"), f"state={state}")
    append_line(env.get("GITHUB_STEP_SUMMARY"), line)
    return 0 if state in SUCCESS_STATES else 1


if __name__ == "__main__":
    sys.exit(main())
