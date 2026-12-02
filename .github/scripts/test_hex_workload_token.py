import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("hex-workload-token.sh")
GITHUB_TOKEN_URL = "https://github-oidc.invalid/token?api-version=2.0"
REQUEST_TOKEN = "mock-github-request-token"
OIDC_TOKEN = "mock-github-oidc-token"
ACCESS_TOKEN = "mock-hex-access-token"
SUCCESS_RESPONSES = [
    {"audience": "hexpm"},
    {"value": OIDC_TOKEN},
    {"access_token": ACCESS_TOKEN},
]
CURL_OPTIONS = ["-fsS", "--max-time", "30"]
EXPECTED_REQUESTS = [
    [*CURL_OPTIONS, "https://hex.pm/api/oidc/audience"],
    [
        *CURL_OPTIONS,
        "--header",
        f"Authorization: Bearer {REQUEST_TOKEN}",
        f"{GITHUB_TOKEN_URL}&audience=hexpm",
    ],
    [
        *CURL_OPTIONS,
        "https://hex.pm/api/oauth/token",
        "--data-urlencode",
        "grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer",
        "--data-urlencode",
        f"assertion={OIDC_TOKEN}",
        "--data-urlencode",
        "scope=package:hexpm/tama_dex",
    ],
]

MOCK_CURL = """#!/usr/bin/env python3
import json
import os
from pathlib import Path
import sys

log = Path(os.environ["MOCK_CURL_LOG"])
with log.open("a") as requests:
    requests.write(json.dumps(sys.argv[1:]) + "\\n")

index = len(log.read_text().splitlines()) - 1
response = json.loads(os.environ["MOCK_CURL_RESPONSES"])[index]
if response is None:
    print("mock HTTP error", file=sys.stderr)
    sys.exit(22)
print(json.dumps(response))
"""


class HexWorkloadTokenTest(unittest.TestCase):
    def run_exchange(self, responses):
        with tempfile.TemporaryDirectory() as directory:
            stub = Path(directory, "curl")
            stub.write_text(MOCK_CURL)
            stub.chmod(0o755)
            log = Path(directory, "requests.jsonl")
            log.touch()

            result = subprocess.run(
                ["bash", str(SCRIPT)],
                env={
                    **os.environ,
                    "PATH": directory + os.pathsep + os.environ["PATH"],
                    "ACTIONS_ID_TOKEN_REQUEST_URL": GITHUB_TOKEN_URL,
                    "ACTIONS_ID_TOKEN_REQUEST_TOKEN": REQUEST_TOKEN,
                    "MOCK_CURL_RESPONSES": json.dumps(responses),
                    "MOCK_CURL_LOG": str(log),
                },
                capture_output=True,
                text=True,
                timeout=15,
            )
            requests = [json.loads(line) for line in log.read_text().splitlines()]
        return result, requests

    def test_exchanges_a_github_oidc_token_for_a_package_scoped_token(self):
        result, requests = self.run_exchange(SUCCESS_RESPONSES)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(requests, EXPECTED_REQUESTS)
        self.assertEqual(result.stdout, f"{ACCESS_TOKEN}\n")
        self.assertEqual(result.stderr, "")

    def test_does_not_request_a_github_token_for_a_different_audience(self):
        result, requests = self.run_exchange([{"audience": "other-registry"}])

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(requests, EXPECTED_REQUESTS[:1])
        self.assertEqual(result.stdout, "")
        self.assertIn("unexpected Workload Identity audience", result.stderr)

    def test_stops_at_an_http_failure(self):
        for stage, name in enumerate(["audience", "github", "exchange"]):
            with self.subTest(stage=name):
                result, requests = self.run_exchange(
                    [*SUCCESS_RESPONSES[:stage], None]
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(requests, EXPECTED_REQUESTS[: stage + 1])
                self.assertEqual(result.stdout, "")
                self.assertIn("mock HTTP error", result.stderr)

    def test_rejects_missing_or_invalid_response_fields(self):
        for stage, body in [
            (0, {}),
            (1, {"value": ""}),
            (2, {}),
            (2, {"access_token": "invalid token"}),
        ]:
            with self.subTest(stage=stage, body=body):
                result, requests = self.run_exchange([*SUCCESS_RESPONSES[:stage], body])
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(requests, EXPECTED_REQUESTS[: stage + 1])
                self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main(verbosity=2)
