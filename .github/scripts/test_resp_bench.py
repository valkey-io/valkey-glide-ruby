"""Unit tests for resp_bench.py; the dispatcher Lambda is stubbed, nothing calls AWS."""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest

import boto3
from botocore.response import StreamingBody
from botocore.stub import Stubber

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import resp_bench  # noqa: E402

FUNCTION = "arn:aws:lambda:us-east-1:123456789012:function:SecretDispatcher:live"
RUN_ID = "ruby-performance-20261211-010203-abc123"


def lambda_response(body, function_error=None):
    payload = json.dumps(body).encode("utf-8")
    response = {"StatusCode": 200, "Payload": StreamingBody(io.BytesIO(payload), len(payload))}
    if function_error:
        response["FunctionError"] = function_error
    return response


class StubbedDispatcher(unittest.TestCase):
    def setUp(self):
        self.client = boto3.client(
            "lambda",
            region_name="us-east-1",
            aws_access_key_id="testing",
            aws_secret_access_key="testing",
        )
        self.stub = Stubber(self.client)
        self.stub.activate()
        self.sleeps = []
        directory = tempfile.mkdtemp()
        self.outputs = os.path.join(directory, "outputs")
        self.summary = os.path.join(directory, "summary")

    def tearDown(self):
        self.stub.assert_no_pending_responses()
        self.stub.deactivate()

    def expect(self, payload, body, function_error=None):
        expected = {"FunctionName": FUNCTION, "Payload": json.dumps(payload).encode("utf-8")}
        self.stub.add_response("invoke", lambda_response(body, function_error), expected)

    def expect_dispatch(self, state="DISPATCHED", mode="performance", gem="1.2.0.pre.rc1", **extra):
        payload = {"operation": "dispatch", "gem_version": gem, "mode": mode, **extra}
        self.expect(payload, {"run_id": RUN_ID, "state": state, "results_prefix": f"runs/ruby/{RUN_ID}"})

    def expect_status(self, state):
        self.expect({"operation": "status", "run_id": RUN_ID}, {"run_id": RUN_ID, "state": state})

    def run_main(self, *argv):
        env = {"RESP_BENCH_FUNCTION": FUNCTION, "GITHUB_OUTPUT": self.outputs, "GITHUB_STEP_SUMMARY": self.summary}
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = resp_bench.main(list(argv), client=self.client, env=env, sleep=self.sleeps.append)
        return code, stdout.getvalue(), stderr.getvalue()

    def read(self, path):
        with open(path, encoding="utf-8") as handle:
            return handle.read()


class GemVersionTest(unittest.TestCase):
    def test_converts_release_and_rc_versions(self):
        self.assertEqual("1.2.0.pre.rc1", resp_bench.gem_version("1.2.0-rc1"))
        self.assertEqual("1.1.0", resp_bench.gem_version("1.1.0"))


class MainTest(StubbedDispatcher):
    def test_started_after_provisioning(self):
        self.expect_dispatch()
        self.expect_status("PROVISIONING")
        self.expect_status("STARTED")

        code, stdout, _ = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(0, code)
        self.assertEqual([resp_bench.POLL_SECONDS], self.sleeps)
        self.assertEqual("state=STARTED\n", self.read(self.outputs))
        self.assertIn("STARTED", self.read(self.summary))

    def test_masks_run_id_before_any_other_output(self):
        self.expect_dispatch()
        self.expect_status("STARTED")

        _, stdout, _ = self.run_main("--version", "1.2.0-rc1")

        self.assertTrue(stdout.startswith(f"::add-mask::{RUN_ID}\n"))
        self.assertEqual(1, stdout.count(RUN_ID))
        self.assertNotIn(RUN_ID, self.read(self.summary))
        self.assertNotIn("SecretDispatcher", stdout)

    def test_smoke_mode_and_prefix_are_passed_through(self):
        self.expect_dispatch(mode="performance-smoke", prefix="gh-check")
        self.expect_status("STARTED")

        code, _, _ = self.run_main("--version", "1.2.0-rc1", "--mode", "performance-smoke", "--prefix", "gh-check")

        self.assertEqual(0, code)

    def test_failed_run_fails_the_job(self):
        self.expect_dispatch()
        self.expect_status("FAILED")

        code, _, _ = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertEqual("state=FAILED\n", self.read(self.outputs))

    def test_dispatch_failed_skips_polling(self):
        self.expect_dispatch(state="DISPATCH_FAILED")

        code, _, _ = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertEqual("state=DISPATCH_FAILED\n", self.read(self.outputs))

    def test_times_out_while_provisioning(self):
        self.expect_dispatch()
        for _ in range(resp_bench.START_POLLS):
            self.expect_status("PROVISIONING")

        code, _, _ = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertEqual(resp_bench.START_POLLS - 1, len(self.sleeps))
        self.assertEqual("state=TIMED_OUT\n", self.read(self.outputs))

    def test_validation_error_is_rejected(self):
        payload = {"operation": "dispatch", "gem_version": "1.2.0.pre.rc1", "mode": "performance"}
        self.expect(payload, {"error": "gem_version must look like X.Y.Z or X.Y.Z.pre.rcN"})

        code, _, stderr = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertIn("gem_version", stderr)
        self.assertEqual("state=REJECTED\n", self.read(self.outputs))

    def test_aws_error_prints_only_the_code(self):
        self.stub.add_client_error(
            "invoke",
            service_error_code="AccessDeniedException",
            service_message=f"not authorized to invoke {FUNCTION}",
        )

        code, stdout, stderr = self.run_main("--version", "1.2.0-rc1")

        self.assertEqual(1, code)
        self.assertIn("AccessDeniedException", stderr)
        self.assertNotIn("SecretDispatcher", stdout + stderr)

    def test_invalid_version_is_refused_before_any_call(self):
        code, _, stderr = self.run_main("--version", "1.2.0.pre.rc1")

        self.assertEqual(2, code)
        self.assertIn("Invalid version", stderr)


if __name__ == "__main__":
    unittest.main()
