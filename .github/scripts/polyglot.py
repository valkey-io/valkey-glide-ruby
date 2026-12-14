"""Check access to the Ruby Polyglot launcher or start a build for a release tag."""

import json
import os
import re
import sys
from contextlib import closing

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError


RELEASE_TAG = re.compile(r"v[0-9]+\.[0-9]+\.[0-9]+(?:-rc[0-9]+)?")
BUILD_ID = re.compile(r"[^:]+:([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})")


def main():
    function = os.environ.get("POLYGLOT_FUNCTION_NAME")
    start_tests = os.environ.get("START_TESTS") == "true"
    tag = os.environ.get("RELEASE_TAG", "")
    if not function:
        sys.exit("The Polyglot launcher is missing its configuration.")
    if start_tests and not RELEASE_TAG.fullmatch(tag):
        sys.exit("Expected a Ruby release tag such as v1.2.0 or v1.2.0-rc1.")

    # A retry after a lost Invoke response could start a second build.
    client = boto3.client("lambda", config=Config(retries={"total_max_attempts": 1}))
    if start_tests:
        response = client.invoke(
            FunctionName=function,
            InvocationType="RequestResponse",
            Payload=json.dumps({"tag": tag}).encode("utf-8"),
        )
        if response["StatusCode"] != 200 or response.get("FunctionError"):
            sys.exit("Could not confirm that the Polyglot build was accepted.")
        with closing(response["Payload"]) as stream:
            body = json.load(stream)
        build_id = body.get("build_id") if isinstance(body, dict) else None
        match = BUILD_ID.fullmatch(build_id) if isinstance(build_id, str) else None
        if not match:
            sys.exit("The launcher returned an invalid build ID.")
        message = f"Run ID: {match[1]}"
    else:
        response = client.invoke(FunctionName=function, InvocationType="DryRun")
        if response["StatusCode"] != 204:
            sys.exit("Polyglot access check failed.")
        message = "Polyglot access check passed."

    print(message)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as handle:
            print(message, file=handle)


if __name__ == "__main__":
    try:
        main()
    except ClientError as error:
        # AWS error messages can include the function ARN.
        code = error.response.get("Error", {}).get("Code", "Unknown")
        sys.exit(f"The Polyglot Lambda invocation failed ({code}).")
    except BotoCoreError as error:
        sys.exit(f"The Polyglot Lambda invocation failed ({type(error).__name__}).")
    except ValueError:
        sys.exit("The launcher returned an invalid response.")
