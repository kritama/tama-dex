import json
import os
from pathlib import Path
import subprocess
from http.server import BaseHTTPRequestHandler, HTTPServer
from threading import Thread
import unittest


VERSION = "0.2.0"
RELEASE = f"/api/packages/tama_dex/releases/{VERSION}"
PACKAGE = f"{RELEASE}/staged"
DOCS = f"{RELEASE}/docs/staged"
STAGED_URL = "https://hex.invalid/approve"
DASHBOARD = "https://hex.pm/dashboard"
TOKEN = "mock-access-token"
CHECKSUM = "a" * 64
OIDC_CLAIMS = {
    "repository": "kritama/tama-dex",
    "workflow_ref": "kritama/tama-dex/.github/workflows/release.yml@refs/heads/main",
    "environment": "release",
}
MISSING = (404, {})
STAGED = (200, {"status": "staged", "html_url": STAGED_URL, "checksum": CHECKSUM})
APPROVED = (200, {"status": "approved", "checksum": CHECKSUM})
SCRIPT = Path(__file__).with_name("hex-release-state.sh")


class HexReleaseStateTest(unittest.TestCase):
    def setUp(self):
        responses = self.responses = {}

        class MockHex(BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path not in responses:
                    self.send_error(500, "Unexpected request path")
                    return

                expected_auth = None if self.path == RELEASE else f"Bearer {TOKEN}"
                if self.headers.get("Authorization") != expected_auth:
                    self.send_error(401)
                    return

                status, body = responses[self.path]
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(body).encode())

            def log_message(self, _format, *_args):
                pass

        server = HTTPServer(("127.0.0.1", 0), MockHex)
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01})
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        self.api_url = f"http://127.0.0.1:{server.server_port}/api"

    def run_release_check(self, responses, token=TOKEN):
        self.responses.clear()
        self.responses.update(responses)
        return subprocess.run(
            ["bash", str(SCRIPT), VERSION, CHECKSUM],
            env={
                **os.environ,
                "HEX_API_URL": self.api_url,
                "HEX_ACCESS_TOKEN": token,
                "NO_PROXY": "127.0.0.1",
                "no_proxy": "127.0.0.1",
            },
            capture_output=True,
            text=True,
            timeout=15,
        )

    def assert_state(self, result, package, docs, approval=DASHBOARD):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            result.stdout, f"package={package}\ndocs={docs}\napproval_url={approval}\n"
        )

    def test_live_package_and_docs_need_no_authentication(self):
        release = {"has_docs": True, "checksum": CHECKSUM, "oidc_claims": OIDC_CLAIMS}
        result = self.run_release_check({RELEASE: (200, release)}, token="")
        self.assert_state(result, "live", "live")

    def test_live_package_with_staged_docs(self):
        release = {"has_docs": False, "checksum": CHECKSUM, "oidc_claims": OIDC_CLAIMS}
        result = self.run_release_check(
            {RELEASE: (200, release), PACKAGE: MISSING, DOCS: STAGED}
        )
        self.assert_state(result, "live", "staged", STAGED_URL)

    def test_staged_and_approved_states_are_independent(self):
        for package, docs, expected in [
            (STAGED, APPROVED, ("staged", "approved")),
            (APPROVED, STAGED, ("approved", "staged")),
        ]:
            with self.subTest(package=expected[0], docs=expected[1]):
                result = self.run_release_check(
                    {RELEASE: MISSING, PACKAGE: package, DOCS: docs}
                )
                self.assert_state(result, *expected, approval=STAGED_URL)

    def test_rejected_expired_and_absent_uploads_are_missing(self):
        for status, response in [
            ("rejected", (200, {"status": "rejected"})),
            ("expired", (200, {"status": "expired"})),
            ("absent", MISSING),
        ]:
            with self.subTest(status=status):
                result = self.run_release_check(
                    {RELEASE: MISSING, PACKAGE: APPROVED, DOCS: response}
                )
                self.assert_state(result, "approved", "missing")

        result = self.run_release_check(
            {RELEASE: MISSING, PACKAGE: MISSING, DOCS: MISSING}
        )
        self.assert_state(result, "missing", "missing")

    def test_unexpected_responses_stop_the_release_check(self):
        for response, diagnostic in [
            ((200, {"status": "unknown"}), "an unknown status"),
            ((200, {}), "without a readable status"),
            ((401, {}), "Hex answered 401"),
            ((503, {}), "Hex answered 503"),
        ]:
            with self.subTest(diagnostic=diagnostic):
                result = self.run_release_check({RELEASE: MISSING, PACKAGE: response})
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertIn(diagnostic, result.stderr)

    def test_live_release_requires_matching_archive_and_provenance(self):
        expected = {"has_docs": True, "checksum": CHECKSUM, "oidc_claims": OIDC_CLAIMS}
        for changes, diagnostic in [
            ({"checksum": "b" * 64}, "does not match the built archive"),
            ({"oidc_claims": {}}, "Workload Identity provenance"),
            ({"has_docs": None}, "did not report whether"),
        ]:
            with self.subTest(diagnostic=diagnostic):
                result = self.run_release_check({RELEASE: (200, {**expected, **changes})})
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertIn(diagnostic, result.stderr)

    def test_staged_package_requires_matching_archive(self):
        staged = {**STAGED[1], "checksum": "b" * 64}
        result = self.run_release_check({RELEASE: MISSING, PACKAGE: (200, staged)})
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("does not match the built archive", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
