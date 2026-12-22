#!/usr/bin/env python3
"""Tests for needs_build.py. Run from anywhere: python tools/ci/phoenix/test_needs_build.py"""

import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).with_name("needs_build.py")

BUILD = "build=true"
SKIP = "broken on purpose"


class NeedsBuild(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = pathlib.Path(tmp.name)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "core.autocrlf", "false")
        # The rule must see old names even where git is set to detect renames.
        self.git("config", "diff.renames", "true")
        for path in ("modules/custom/lua/bots.lua", "scripts/globals/moved.lua", "src/map/main.cpp", "ANIL-CHANGES.md"):
            self.write(path, f"{path}\n" * 20)
        self.commit("base")
        self.git("checkout", "-q", "-b", "pr")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.dir, check=True, capture_output=True)

    def write(self, path, text="changed\n"):
        file = self.dir / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)

    def run_script(self, cwd=None):
        # Without the ceiling, git could find a repo above the temp folder.
        env = {**os.environ, "GIT_CEILING_DIRECTORIES": str((cwd or self.dir).parent)}
        out = subprocess.run([sys.executable, str(SCRIPT)], cwd=cwd or self.dir, env=env, capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout.strip()

    def merged(self):
        """Commit the PR's changes and check out its merge commit, as GitHub does for a pull request."""
        self.commit("change")
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "--no-ff", "-m", "merge", "pr")
        return self.run_script()

    def test_only_scripts(self):
        self.write("modules/custom/lua/bots.lua")
        self.write("modules/custom/README.md")
        self.write("addons/trackid/caf\u00e9 data.lua")
        self.write("ANIL-CHANGES.md")
        self.assertEqual(self.merged(), SKIP)

    def test_deleted_script(self):
        (self.dir / "modules/custom/lua/bots.lua").unlink()
        self.assertEqual(self.merged(), SKIP)

    def test_change_on_the_base_branch_does_not_count(self):
        self.write("modules/custom/lua/bots.lua")
        self.commit("script")
        self.git("checkout", "-q", "main")
        self.write("src/map/main.cpp")
        self.commit("core")
        self.git("checkout", "-q", "pr")
        self.assertEqual(self.merged(), SKIP)

    def test_one_file_outside(self):
        for path in (
            "src/map/main.cpp",
            "scripts/globals/moved.lua",
            "modules/init.txt",
            "modules/era/lua/tp.lua",
            "modules/custom/cpp/bots.cpp",
            "modules/custom/v1_closed.txt",
            "modules/customs/bots.lua",
            "docs/ANIL-CHANGES.md",
            "README.md",
            "addons/trackid/icon.png",
            ".github/workflows/phoenix_checks.yml",
        ):
            with self.subTest(path):
                self.git("checkout", "-q", "-B", "pr", "main")
                self.write("modules/custom/lua/bots.lua", f"for {path}\n")
                self.write(path, f"changed for {path}\n")
                self.assertEqual(self.merged(), BUILD)

    def test_rename_from_outside(self):
        self.git("mv", "scripts/globals/moved.lua", "modules/custom/lua/moved.lua")
        self.assertEqual(self.merged(), BUILD)

    def test_rename_to_outside(self):
        self.git("mv", "modules/custom/lua/bots.lua", "scripts/globals/bots.lua")
        self.assertEqual(self.merged(), BUILD)

    def test_no_changes(self):
        self.assertEqual(self.merged(), BUILD)

    def test_not_a_merge_commit(self):
        # Only the last commit would be compared, and it could hide a change outside.
        self.write("src/map/main.cpp")
        self.commit("core")
        self.write("modules/custom/lua/bots.lua")
        self.commit("script")
        self.assertEqual(self.run_script(), BUILD)

    def test_unreadable_list(self):
        with tempfile.TemporaryDirectory() as empty:
            self.assertEqual(self.run_script(pathlib.Path(empty)), BUILD)


if __name__ == "__main__":
    unittest.main()
