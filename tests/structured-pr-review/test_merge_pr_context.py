#!/usr/bin/env python3
"""
test_merge_pr_context.py — unit tests for merge-pr-context.py

Tests:
  (a) all three blobs present → exit 0, valid pr-context-v0 with blobs_present
  (b) only fetch-pr blob → exit 1 (partial), blobs_present == ["fetch-pr"]
  (c) no fetch-pr blob → exit 2 (error)
  (d) MERGE_DEBUG=1 emits skipped-line diagnostics to stderr

No network calls; all data is synthetic.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import textwrap
import unittest

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SCRIPT = os.path.join(REPO_ROOT, "structured-pr-review", "scripts", "merge-pr-context.py")

FETCH_PR_BLOB = json.dumps({
    "source": "fetch-pr",
    "pr_number": 42,
    "repo": "owner/repo",
    "url": "https://github.com/owner/repo/pull/42",
    "title": "Test PR",
    "body": "hello",
    "head_ref": "feat/test",
    "base_ref": "main",
    "head_sha": "abc123",
    "state": "open",
    "files_changed": 1,
    "additions": 5,
    "deletions": 2,
    "diff": "diff --git a/x.py b/x.py\n+pass",
})

FETCH_CI_BLOB = json.dumps({
    "source": "fetch-ci",
    "sha": "abc123",
    "repo": "owner/repo",
    "overall": "pass",
    "total": 2,
    "passed": 2,
    "failed": 0,
    "pending": 0,
    "runs": [
        {"name": "test", "status": "completed", "conclusion": "success", "details_url": ""},
    ],
})

FETCH_REVIEWS_BLOB = json.dumps({
    "source": "fetch-reviews",
    "repo": "owner/repo",
    "pr_number": 42,
    "review_count": 1,
    "inline_count": 0,
    "reviews": [
        {"id": 1, "author": "alice", "state": "APPROVED", "body": "lgtm", "submitted_at": ""},
    ],
    "inline_comments": [],
})


def _run(stdin: str, env: dict | None = None) -> subprocess.CompletedProcess:
    merged_env = {**os.environ}
    if env:
        merged_env.update(env)
    return subprocess.run(
        [sys.executable, SCRIPT],
        input=stdin,
        capture_output=True,
        text=True,
        env=merged_env,
    )


class TestMergePrContextAllBlobs(unittest.TestCase):
    """(a) All three blobs present — exit 0, envelope complete."""

    def setUp(self):
        stdin = "\n".join([FETCH_PR_BLOB, FETCH_CI_BLOB, FETCH_REVIEWS_BLOB])
        self.result = _run(stdin)

    def test_exit_code_zero(self):
        self.assertEqual(self.result.returncode, 0,
                         f"expected exit 0, got {self.result.returncode}\nstderr: {self.result.stderr}")

    def test_valid_json_output(self):
        out = self.result.stdout.strip()
        self.assertTrue(out, "stdout should not be empty")
        data = json.loads(out)
        self.assertEqual(data["schema"], "pr-context-v0")

    def test_blobs_present_has_all_three(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(sorted(data["blobs_present"]),
                         ["fetch-ci", "fetch-pr", "fetch-reviews"])

    def test_pr_fields_mapped(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["pr_number"], 42)
        self.assertEqual(data["repo"], "owner/repo")
        self.assertEqual(data["title"], "Test PR")

    def test_ci_section_present(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["ci"]["overall"], "pass")
        self.assertEqual(data["ci"]["passed"], 2)

    def test_reviews_section_present(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["reviews"]["review_count"], 1)


class TestMergePrContextMissingOptionalBlobs(unittest.TestCase):
    """(b) Only fetch-pr blob present — exit 1 (partial)."""

    def setUp(self):
        self.result = _run(FETCH_PR_BLOB)

    def test_exit_code_one(self):
        self.assertEqual(self.result.returncode, 1,
                         f"expected exit 1 (partial), got {self.result.returncode}\nstderr: {self.result.stderr}")

    def test_valid_json_output(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["schema"], "pr-context-v0")

    def test_blobs_present_only_pr(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["blobs_present"], ["fetch-pr"])

    def test_ci_defaults_to_none(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["ci"]["overall"], "none")
        self.assertEqual(data["ci"]["total"], 0)

    def test_reviews_default_empty(self):
        data = json.loads(self.result.stdout.strip())
        self.assertEqual(data["reviews"]["review_count"], 0)
        self.assertEqual(data["reviews"]["inline_comments"], [])

    def test_stderr_mentions_optional_blobs(self):
        self.assertIn("optional blobs absent", self.result.stderr)


class TestMergePrContextNoPrBlob(unittest.TestCase):
    """(c) No fetch-pr blob — exit 2 (error)."""

    def test_exit_code_two_when_only_ci(self):
        result = _run(FETCH_CI_BLOB)
        self.assertEqual(result.returncode, 2,
                         f"expected exit 2, got {result.returncode}")

    def test_exit_code_two_on_empty_input(self):
        result = _run("")
        self.assertEqual(result.returncode, 2)

    def test_error_message_in_stderr(self):
        result = _run("")
        self.assertIn("no fetch-pr blob", result.stderr)


class TestMergePrContextDebugMode(unittest.TestCase):
    """(d) MERGE_DEBUG=1 emits diagnostics for skipped/unrecognised lines."""

    def test_debug_reports_unknown_source(self):
        unknown_blob = json.dumps({"source": "unknown-thing", "data": 1})
        stdin = "\n".join([FETCH_PR_BLOB, unknown_blob])
        result = _run(stdin, env={"MERGE_DEBUG": "1"})
        self.assertIn("MERGE_DEBUG", result.stderr)
        self.assertIn("unknown-thing", result.stderr)

    def test_debug_reports_bad_json(self):
        stdin = "\n".join([FETCH_PR_BLOB, "not-json-at-all"])
        result = _run(stdin, env={"MERGE_DEBUG": "1"})
        self.assertIn("MERGE_DEBUG", result.stderr)

    def test_no_debug_output_without_flag(self):
        unknown_blob = json.dumps({"source": "ignored", "data": 1})
        stdin = "\n".join([FETCH_PR_BLOB, unknown_blob])
        result = _run(stdin)
        # Without MERGE_DEBUG there should be no [MERGE_DEBUG] lines
        self.assertNotIn("[MERGE_DEBUG]", result.stderr)


if __name__ == "__main__":
    unittest.main()
