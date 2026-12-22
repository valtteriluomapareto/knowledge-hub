"""Run the release shell gates against an offline Git remote and fake GitHub API."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PROJECT = Path("App/KnowledgeHub.xcodeproj/project.pbxproj")


class ReleaseActions(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = dict(os.environ, GITHUB_REF="refs/heads/main", GITHUB_REPOSITORY="example/app",
                        GITHUB_SERVER_URL="https://github.com", GITHUB_STEP_SUMMARY="summary",
                        PATH=str(self.root) + os.pathsep + os.environ["PATH"])
        self.env["GIT_CONFIG_GLOBAL"] = os.devnull
        self.env["GIT_CONFIG_NOSYSTEM"] = "1"
        self.git("init", "-q", "-b", "main")
        self.git("init", "-q", "--bare", "remote.git")
        self.git("remote", "add", "origin", str(self.root / "remote.git"))
        (self.root / PROJECT).parent.mkdir(parents=True)
        shutil.copy(ROOT / PROJECT, self.root / PROJECT)
        (self.root / "scripts").mkdir()
        shutil.copy(ROOT / "scripts/version.py", self.root / "scripts")
        shutil.copy(ROOT / "scripts/check-release.sh", self.root / "scripts")
        self.git("add", "App", "scripts")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.org", "commit", "-qm", "Initial")
        self.env["GITHUB_SHA"] = self.git("rev-parse", "HEAD")
        fake = self.root / "gh"
        fake.write_text("""#!/bin/bash
case "$2" in
  */git/ref/heads/main) echo "${REMOTE_MAIN:-$GITHUB_SHA}" ;;
  */actions/workflows/*)
    printf '{"workflow_runs":[{"run_number":2,"head_sha":"%s","conclusion":"%s","status":"completed"},{"run_number":1,"head_sha":"%s","conclusion":"success","status":"completed"}]}' "$GITHUB_SHA" "$CI_RESULT" "$GITHUB_SHA" ;;
  *) exit 2 ;;
esac
""")
        fake.chmod(0o700)

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, env=self.env, text=True).strip()

    def run_script(self, script, success, **env):
        result = subprocess.run(["bash", ROOT / "scripts" / script], cwd=self.root,
                                env={**self.env, **env}, capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)

    def test_release_requires_latest_success(self):
        self.run_script("check-release.sh", False, CI_RESULT="failure")
        self.run_script("check-release.sh", False, CI_RESULT="success", GITHUB_REF="refs/heads/other")
        self.run_script("check-release.sh", False, CI_RESULT="success", GITHUB_SHA="stale")
        self.run_script("check-release.sh", True, CI_RESULT="success")

    def test_main_advanced_after_checkout(self):
        self.run_script("check-release.sh", False, CI_RESULT="success", REMOTE_MAIN="advanced")
        self.run_script("bump-version.sh", False, BUMP="patch", REMOTE_MAIN="advanced")
        self.assertEqual(self.git("ls-remote", "--heads", "origin"), "")

    def test_bump_creates_only_a_project_branch(self):
        self.run_script("bump-version.sh", False, BUMP="2.1.0")
        self.run_script("bump-version.sh", False, BUMP="minor", GITHUB_SHA="stale")
        self.run_script("bump-version.sh", False, BUMP="patch", GITHUB_REF="refs/heads/topic")
        self.assertEqual(self.git("ls-remote", "--heads", "origin"), "")
        initial = self.env["GITHUB_SHA"]
        self.run_script("bump-version.sh", True, BUMP="patch")
        remote = self.git("ls-remote", "--heads", "origin")
        self.assertEqual(len(remote.splitlines()), 1)
        self.assertIn("refs/heads/release/bump-", remote)
        self.assertEqual(self.git("diff", "--name-only", initial, "HEAD"), str(PROJECT))
        self.assertIn("/compare/main...", (self.root / "summary").read_text())
        self.git("switch", "--detach", initial)
        self.run_script("bump-version.sh", False, BUMP="patch")
        self.assertEqual(self.git("ls-remote", "--heads", "origin"), remote)

    def test_unrelated_edits_are_never_committed(self):
        with (self.root / "scripts/version.py").open("a") as source:
            source.write("\n# unexpected change\n")
        self.run_script("bump-version.sh", False, BUMP="major")
        self.assertEqual(self.git("ls-remote", "--heads", "origin"), "")
