"""Unit tests for internal_tests.py; CodeBuild is stubbed, nothing calls AWS."""

import contextlib
import io
import os
import sys
import tempfile
import unittest

import boto3
from botocore.stub import Stubber

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import internal_tests  # noqa: E402

PROJECT = "SecretProject"
TAG = "v1.2.0-rc1"


def build(uuid, status="IN_PROGRESS", phase="INSTALL", branch=TAG):
    variables = [] if branch is None else [{"name": "GIT_BRANCH", "value": branch, "type": "PLAINTEXT"}]
    return {
        "id": f"{PROJECT}:{uuid}",
        "buildStatus": status,
        "currentPhase": phase,
        "environment": {
            "type": "LINUX_CONTAINER",
            "image": "aws/codebuild/standard:7.0",
            "computeType": "BUILD_GENERAL1_SMALL",
            "environmentVariables": variables,
        },
    }


class StubbedCodeBuild(unittest.TestCase):
    def setUp(self):
        self.client = boto3.client(
            "codebuild",
            region_name="us-east-1",
            aws_access_key_id="testing",
            aws_secret_access_key="testing",
        )
        self.stub = Stubber(self.client)
        self.stub.activate()
        self.sleeps = []

    def tearDown(self):
        self.stub.assert_no_pending_responses()
        self.stub.deactivate()

    def expect_recent(self, *builds):
        ids = [b["id"] for b in builds]
        self.stub.add_response(
            "list_builds_for_project",
            {"ids": ids} if ids else {},
            {"projectName": PROJECT, "sortOrder": "DESCENDING"},
        )
        if ids:
            self.stub.add_response("batch_get_builds", {"builds": list(builds)}, {"ids": ids})

    def expect_start(self, uuid, token=None):
        params = {
            "projectName": PROJECT,
            "environmentVariablesOverride": [{"name": "GIT_BRANCH", "value": TAG, "type": "PLAINTEXT"}],
        }
        if token:
            params["idempotencyToken"] = token
        self.stub.add_response("start_build", {"build": build(uuid, phase="SUBMITTED")}, params)

    def expect_poll(self, uuid, status="IN_PROGRESS", phase="INSTALL"):
        self.stub.add_response(
            "batch_get_builds",
            {"builds": [build(uuid, status=status, phase=phase)]},
            {"ids": [f"{PROJECT}:{uuid}"]},
        )

    def expect_stop(self, uuid):
        self.stub.add_response(
            "stop_build",
            {"build": build(uuid, phase="INSTALL")},
            {"id": f"{PROJECT}:{uuid}"},
        )

    def run_start(self, mode="start", force=False, **kwargs):
        seen = []
        result = internal_tests.start_internal_tests(
            self.client,
            PROJECT,
            TAG,
            mode,
            force=force,
            on_run_id=seen.append,
            sleep=self.sleeps.append,
            **kwargs,
        )
        return result, seen


class StartModeTest(StubbedCodeBuild):
    def test_starts_and_waits_until_running(self):
        self.expect_recent(build("old", status="SUCCEEDED", branch="v1.1.0-rc3"))
        self.expect_start("new")
        self.expect_poll("new", phase="QUEUED")
        self.expect_poll("new", phase="PROVISIONING")
        self.expect_poll("new", phase="INSTALL")

        (state, found), seen = self.run_start()

        self.assertEqual(("STARTED", "new"), (state, found))
        self.assertEqual(["new"], seen)
        self.assertEqual([internal_tests.POLL_SECONDS] * 2, self.sleeps)

    def test_starts_when_project_has_no_builds(self):
        self.expect_recent()
        self.expect_start("new")
        self.expect_poll("new")

        (state, found), _ = self.run_start()

        self.assertEqual(("STARTED", "new"), (state, found))

    def test_passes_idempotency_token(self):
        self.expect_recent()
        self.expect_start("new", token="tok")
        self.expect_poll("new")

        (state, _), _ = self.run_start(idempotency_token="tok")

        self.assertEqual("STARTED", state)

    def test_reuses_running_build_for_same_tag(self):
        self.expect_recent(build("running"))

        (state, found), seen = self.run_start()

        self.assertEqual(("REUSED", "running"), (state, found))
        self.assertEqual(["running"], seen)

    def test_reuses_passed_build_for_same_tag(self):
        self.expect_recent(build("passed", status="SUCCEEDED", phase="COMPLETED"))

        (state, found), _ = self.run_start()

        self.assertEqual(("REUSED", "passed"), (state, found))

    def test_retries_after_failed_build_for_same_tag(self):
        self.expect_recent(build("failed", status="FAILED", phase="COMPLETED"))
        self.expect_start("retry")
        self.expect_poll("retry")

        (state, found), _ = self.run_start()

        self.assertEqual(("STARTED", "retry"), (state, found))

    def test_force_starts_new_build_despite_passed_one(self):
        self.expect_recent(build("passed", status="SUCCEEDED", phase="COMPLETED"))
        self.expect_start("forced")
        self.expect_poll("forced")

        (state, found), _ = self.run_start(force=True)

        self.assertEqual(("STARTED", "forced"), (state, found))

    def test_force_is_busy_while_same_tag_runs(self):
        self.expect_recent(build("running"))

        (state, found), seen = self.run_start(force=True)

        self.assertEqual(("BUSY", None), (state, found))
        self.assertEqual([], seen)

    def test_busy_while_other_tag_runs(self):
        self.expect_recent(build("other", branch="v1.1.0-rc3"))

        (state, found), _ = self.run_start()

        self.assertEqual(("BUSY", None), (state, found))

    def test_busy_while_run_without_git_branch_runs(self):
        self.expect_recent(build("manual", branch=None))

        (state, _), _ = self.run_start()

        self.assertEqual("BUSY", state)

    def test_failed_to_start(self):
        self.expect_recent()
        self.expect_start("broken")
        self.expect_poll("broken", status="FAULT", phase="COMPLETED")

        (state, found), seen = self.run_start()

        self.assertEqual(("FAILED_TO_START", "broken"), (state, found))
        self.assertEqual(["broken"], seen)

    def test_times_out_in_queue_without_stopping(self):
        self.expect_recent()
        self.expect_start("queued")
        for _ in range(3):
            self.expect_poll("queued", phase="QUEUED")

        (state, found), _ = self.run_start(start_polls=3)

        self.assertEqual(("TIMED_OUT", "queued"), (state, found))
        self.assertEqual(2, len(self.sleeps))


class SmokeModeTest(StubbedCodeBuild):
    def test_starts_then_stops(self):
        self.expect_recent()
        self.expect_start("smoke")
        self.expect_poll("smoke", phase="QUEUED")
        self.expect_poll("smoke", phase="DOWNLOAD_SOURCE")
        self.expect_stop("smoke")
        self.expect_poll("smoke", phase="INSTALL")
        self.expect_poll("smoke", status="STOPPED", phase="COMPLETED")

        (state, found), seen = self.run_start(mode="smoke")

        self.assertEqual(("SMOKE_PASSED", "smoke"), (state, found))
        self.assertEqual(["smoke"], seen)

    def test_never_reuses(self):
        self.expect_recent(build("passed", status="SUCCEEDED", phase="COMPLETED"))
        self.expect_start("smoke")
        self.expect_poll("smoke")
        self.expect_stop("smoke")
        self.expect_poll("smoke", status="STOPPED", phase="COMPLETED")

        (state, found), _ = self.run_start(mode="smoke")

        self.assertEqual(("SMOKE_PASSED", "smoke"), (state, found))

    def test_busy_while_any_build_runs(self):
        self.expect_recent(build("running"))

        (state, _), _ = self.run_start(mode="smoke")

        self.assertEqual("BUSY", state)

    def test_stops_build_that_times_out_in_queue(self):
        self.expect_recent()
        self.expect_start("queued")
        self.expect_poll("queued", phase="QUEUED")
        self.expect_stop("queued")
        self.expect_poll("queued", status="STOPPED", phase="COMPLETED")

        (state, found), _ = self.run_start(mode="smoke", start_polls=1)

        self.assertEqual(("TIMED_OUT", "queued"), (state, found))

    def test_stop_unconfirmed(self):
        self.expect_recent()
        self.expect_start("stuck")
        self.expect_poll("stuck")
        self.expect_stop("stuck")
        self.expect_poll("stuck")
        self.expect_poll("stuck")

        (state, found), _ = self.run_start(mode="smoke", stop_polls=2)

        self.assertEqual(("STOP_UNCONFIRMED", "stuck"), (state, found))


class MainTest(StubbedCodeBuild):
    def setUp(self):
        super().setUp()
        self.tmp = tempfile.TemporaryDirectory()
        self.outputs = os.path.join(self.tmp.name, "outputs")
        self.summary = os.path.join(self.tmp.name, "summary")
        self.env = {
            "INTERNAL_TESTS_PROJECT": PROJECT,
            "GITHUB_OUTPUT": self.outputs,
            "GITHUB_STEP_SUMMARY": self.summary,
            "GITHUB_RUN_ID": "42",
            "GITHUB_RUN_ATTEMPT": "2",
        }

    def tearDown(self):
        super().tearDown()
        self.tmp.cleanup()

    def run_main(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = internal_tests.main(list(argv), client=self.client, env=self.env, sleep=self.sleeps.append)
        return code, out.getvalue(), err.getvalue()

    def read(self, path):
        with open(path, encoding="utf-8") as handle:
            return handle.read()

    def test_writes_run_id_state_and_summary(self):
        self.expect_recent()
        self.expect_start("abc-123", token=f"{TAG}-42-2")
        self.expect_poll("abc-123")

        code, out, err = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(0, code)
        self.assertEqual("run-id=abc-123\nstate=STARTED\n", self.read(self.outputs))
        self.assertIn("STARTED", self.read(self.summary))
        self.assertIn("Run ID: abc-123", self.read(self.summary))
        self.assertNotIn(PROJECT, out + err + self.read(self.outputs) + self.read(self.summary))

    def test_aws_error_prints_only_code_and_keeps_run_id(self):
        self.expect_recent()
        self.expect_start("abc-123", token=f"{TAG}-42-2")
        self.stub.add_client_error(
            "batch_get_builds",
            service_error_code="AccessDeniedException",
            service_message=f"not authorized on arn:aws:codebuild:us-east-1:123456789012:project/{PROJECT}",
        )

        code, out, err = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertIn("AccessDeniedException", err)
        self.assertNotIn(PROJECT, out + err)
        self.assertNotIn("123456789012", out + err)
        self.assertEqual("run-id=abc-123\nstate=AWS_ERROR\n", self.read(self.outputs))

    def test_busy_exits_nonzero_without_run_id(self):
        self.expect_recent(build("other", branch="v1.1.0-rc3"))

        code, _, _ = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertEqual("state=BUSY\n", self.read(self.outputs))

    def test_rejects_invalid_version(self):
        for version in ("v1.2.0-rc1", "1.2", "1.2.0-beta1", "1.2.0-rc1; echo", "1.2.0-rc1\n"):
            code, _, err = self.run_main("--version", version)
            self.assertEqual(2, code, version)
            self.assertIn("Invalid version", err)

    def test_requires_project(self):
        del self.env["INTERNAL_TESTS_PROJECT"]

        code, _, err = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(2, code)
        self.assertIn("INTERNAL_TESTS_PROJECT", err)


if __name__ == "__main__":
    unittest.main()
