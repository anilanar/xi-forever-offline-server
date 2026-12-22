#!/usr/bin/env python3
"""Decide whether a pull request needs the server builds and their tests.

Prints "build=false" when the PR only changes scripts, else "build=true", for phoenix_checks.yml to add to
GITHUB_OUTPUT. Script-only means that every changed file, old names of renames included, is a .lua or .md file
under modules/custom/ or addons/, or is ANIL-CHANGES.md. When the list of files can't be worked out, it builds.

Run on the merge commit GitHub checks out for a pull request: python tools/ci/phoenix/needs_build.py
"""

import subprocess
import sys

FOLDERS = ("modules/custom/", "addons/")
EXTENSIONS = (".lua", ".md")
FILES = ("ANIL-CHANGES.md",)


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, encoding="utf-8").stdout


def is_script(path):
    return path in FILES or (path.startswith(FOLDERS) and path.endswith(EXTENSIONS))


def changed_files():
    # Fails unless HEAD is a merge: HEAD^1 is only the PR's base there.
    git("rev-parse", "--verify", "HEAD^2")
    # Without rename detection a rename lists both names, and -z keeps unusual names unquoted.
    return [path for path in git("diff", "--name-only", "--no-renames", "-z", "HEAD^1", "HEAD").split("\0") if path]


def needs_build():
    try:
        changed = changed_files()
    except (OSError, UnicodeError, subprocess.CalledProcessError) as error:
        print(f"Building: can't list the changed files ({error})", file=sys.stderr)
        return True

    if not changed:
        print("Building: no changed files found", file=sys.stderr)
        return True

    outside = [path for path in changed if not is_script(path)]
    if outside:
        print(f"Building: {len(outside)} changed file(s) are not scripts, such as {outside[0]!a}", file=sys.stderr)
        return True

    print(f"Not building: all {len(changed)} changed file(s) are scripts", file=sys.stderr)
    return False


if __name__ == "__main__":
    print(f"build={str(needs_build()).lower()}")
