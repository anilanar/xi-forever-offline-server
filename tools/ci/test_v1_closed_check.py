#!/usr/bin/env python3
"""Tests for v1_closed_check.py, in a throwaway git repository (no network, nothing outside a temp folder).

  python tools/ci/test_v1_closed_check.py
"""

import os
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import v1_closed_check as v1  # noqa: E402

LIST = """# test list
file src/closed.cpp
marked lua/mixed.lua
"""

MIXED = """local shared = 1

-- V1 BEGIN: calling a Trust (closed: serious fixes only)
local function call()
    return 1
end
-- V1 END: calling a Trust

local function menu()
    return 2
end

-- V1 BEGIN: the Trust's tick
local function tick()
    return 3
end
-- V1 END: the Trust's tick
"""


class Repo:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.old = os.getcwd()
        os.chdir(self.dir)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "core.autocrlf", "false")
        self.write("modules/custom/v1_closed.txt", LIST)
        self.write("src/closed.cpp", "int a = 1;\n")
        self.write("src/open.cpp", "int b = 1;\n")
        self.write("lua/mixed.lua", MIXED)
        self.commit("base")
        self.git("checkout", "-q", "-b", "pr")

    def git(self, *args):
        return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout

    def write(self, path, text):
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    def close(self):
        os.chdir(self.old)
        self.tmp.cleanup()


class V1ClosedCheck(unittest.TestCase):
    def setUp(self):
        self.repo = Repo()

    def tearDown(self):
        self.repo.close()

    def run_check(self, head="pr"):
        return v1.check("main", head, LIST)

    def edit_mixed(self, old, new):
        text = MIXED.replace(old, new)
        self.assertNotEqual(text, MIXED, "the test's edit did not apply")
        self.repo.write("lua/mixed.lua", text)

    def test_nothing_closed(self):
        self.repo.write("src/open.cpp", "int b = 2;\n")
        self.edit_mixed("    return 2", "    return 22")
        self.repo.commit("shared parts only")
        self.assertEqual(self.run_check(), [])

    def test_closed_file(self):
        self.repo.write("src/closed.cpp", "int a = 2;\n")
        self.repo.commit("closed file")
        found = self.run_check()
        self.assertEqual(len(found), 1)
        self.assertIn("src/closed.cpp", found[0])
        self.assertIn("+1 -1", found[0])

    def test_change_inside_a_block(self):
        self.edit_mixed("    return 3", "    return 33")
        self.repo.commit("inside the tick")
        found = self.run_check()
        self.assertEqual(len(found), 1)
        self.assertIn("the Trust's tick", found[0])

    def test_line_added_inside_a_block(self):
        self.edit_mixed("    return 1\n", "    print('x')\n    return 1\n")
        self.repo.commit("a line put in")
        found = self.run_check()
        self.assertEqual(len(found), 1)
        self.assertIn("calling a Trust", found[0])
        self.assertIn("1 line(s) added", found[0])

    def test_line_removed_from_a_block(self):
        self.edit_mixed("local function tick()\n    return 3\nend\n", "local function tick()\nend\n")
        self.repo.commit("a line taken out")
        found = self.run_check()
        self.assertEqual(len(found), 1)
        self.assertIn("the Trust's tick", found[0])

    def test_insertion_right_after_begin(self):
        self.edit_mixed("-- V1 BEGIN: the Trust's tick\n", "-- V1 BEGIN: the Trust's tick\nlocal x = 1\n")
        self.repo.commit("right after BEGIN")
        self.assertTrue(any("the Trust's tick" in f for f in self.run_check()))

    def test_insertion_just_outside_is_free(self):
        self.edit_mixed("-- V1 END: calling a Trust\n\n", "-- V1 END: calling a Trust\n\nlocal y = 2\n")
        self.repo.commit("between the blocks")
        self.assertEqual(self.run_check(), [])

    def test_marks_taken_out(self):
        text =MIXED.replace("-- V1 BEGIN: the Trust's tick\n", "").replace("-- V1 END: the Trust's tick\n", "")
        self.repo.write("lua/mixed.lua", text)
        self.repo.commit("marks gone")
        found = self.run_check()
        self.assertTrue(any("2 -> 1" in f for f in found), found)
        self.assertTrue(any("the Trust's tick" in f for f in found), found)

    def test_broken_marks(self):
        self.edit_mixed("-- V1 END: calling a Trust\n", "")
        self.repo.commit("an END lost")
        found = self.run_check()
        self.assertTrue(any("marks are broken" in f for f in found), found)

    def test_working_tree(self):
        self.edit_mixed("    return 1", "    return 11")
        found = v1.check("main", None, LIST)
        self.assertEqual(len(found), 1)
        self.assertIn("calling a Trust", found[0])

    def test_only_what_the_branch_adds(self):
        # a change on main after the branch point is not the PR's
        self.repo.git("checkout", "-q", "main")
        self.repo.write("src/closed.cpp", "int a = 3;\n")
        self.repo.commit("main moves on")
        self.repo.git("checkout", "-q", "pr")
        self.repo.write("src/open.cpp", "int b = 9;\n")
        self.repo.commit("pr")
        self.assertEqual(self.run_check(), [])

    def test_main_warns_only_unless_strict(self):
        self.repo.write("src/closed.cpp", "int a = 2;\n")
        self.repo.commit("closed file")
        report = os.path.join(self.repo.dir, "report.md")
        self.assertEqual(v1.main(["main", "pr", "--output", report]), 0)
        self.assertEqual(v1.main(["main", "pr", "--strict"]), 1)
        with open(report, encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn("<!-- v1-closed-check -->", text)
        self.assertIn("src/closed.cpp", text)

    def test_the_base_list_is_used(self):
        # the PR takes the closed file off the list and changes it: the base's list still names it
        self.repo.write("modules/custom/v1_closed.txt", "marked lua/mixed.lua\n")
        self.repo.write("src/closed.cpp", "int a = 5;\n")
        self.repo.commit("hide it")
        self.assertEqual(v1.main(["main", "pr", "--strict"]), 1)


class RealMarks(unittest.TestCase):
    """The repository's own marked files: their marks are whole (every BEGIN has its END)."""

    def test_marks_whole(self):
        root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        with open(os.path.join(root, v1.LIST), encoding="utf-8") as handle:
            whole, marked = v1.read_list(handle.read())
        self.assertTrue(whole and marked)
        for path in marked:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
                blocks, problems = v1.blocks_of(handle.read())
            self.assertEqual(problems, [], path)
            self.assertGreater(len(blocks), 0, path)
        for path in whole:
            self.assertTrue(os.path.exists(os.path.join(root, path)), path)


if __name__ == "__main__":
    unittest.main(verbosity=1)
