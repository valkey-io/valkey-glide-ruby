#!/usr/bin/env python3
"""Start a resp-bench performance or stability run for a published Ruby GLIDE version.

Invokes the resp-bench release dispatcher Lambda to start a run, then polls its
status until the benchmark has started (or failed to). It never waits for
results; engineers review the report separately.

Output lands in a public GitHub Actions log. It includes the run ID, so that the
run can be followed in AWS. The function, region and account come from masked
secrets and are never printed.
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
MODES = ("performance", "stability", "smoke")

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


def wait_until_started(client, function, run_id):
    """Poll status until the run leaves the waiting states; return the final state."""
    for attempt in range(START_POLLS):
        state = invoke(client, function, {"operation": "status", "run_id": run_id})["state"]
        if state not in WAITING_STATES:
            return state
        if attempt < START_POLLS - 1:
            time.sleep(POLL_SECONDS)
    return "TIMED_OUT"


def start_benchmark(client, function, version, mode, prefix=""):
    """Dispatch a run and wait for it to start. Returns the final state."""
    payload = {"operation": "dispatch", "gem_version": gem_version(version), "mode": mode}
    if prefix:
        payload["prefix"] = prefix
    dispatched = invoke(client, function, payload)
    run_id = dispatched["run_id"]
    report(f"Run ID: {run_id}")
    if dispatched["state"] == "DISPATCH_FAILED":
        return "DISPATCH_FAILED"
    return wait_until_started(client, function, run_id)


def report(line):
    """Print a line to the log at once and add it to the job summary."""
    print(line, flush=True)
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(line + "\n\n")


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", required=True, help="Release version, X.Y.Z or X.Y.Z-rcN")
    parser.add_argument("--mode", choices=MODES, default="performance", help="dispatcher run mode")
    parser.add_argument("--prefix", default="", help="optional label added to the run ID")
    return parser.parse_args()


def main():
    args = parse_args()

    if not VERSION_PATTERN.fullmatch(args.version):
        print(f"Invalid version {args.version!r}: expected X.Y.Z or X.Y.Z-rcN", file=sys.stderr)
        return 2
    function = os.environ.get("RESP_BENCH_FUNCTION")
    if not function:
        print("RESP_BENCH_FUNCTION is not set", file=sys.stderr)
        return 2

    client = boto3.client("lambda", config=Config(retries={"mode": "standard", "max_attempts": 5}))
    try:
        state = start_benchmark(client, function, args.version, args.mode, args.prefix)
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

    report(f"resp-bench {args.mode} for valkey-glide-rb {gem_version(args.version)}: {state}, {MESSAGES[state]}")
    return 0 if state in SUCCESS_STATES else 1


if __name__ == "__main__":
    sys.exit(main())
