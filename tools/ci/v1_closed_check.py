#!/usr/bin/env python3
"""Squadmates V1 closed-parts check (Squadmates V2 design, section 4.1).

Names every change a branch makes to a closed V1 part, so that such a change is always a decision and never an accident:
  - a whole file listed as "file" in modules/custom/v1_closed.txt;
  - a line between "V1 BEGIN" and "V1 END" in a file listed as "marked" (on either side of the change: a line taken out
    of a block counts as much as one put in), and any change to the BEGIN / END lines themselves.

It only warns: the exit code is 0 unless --strict is given (then 1 when something closed changed).

  python tools/ci/v1_closed_check.py <base> [<head>] [--output report.md] [--strict]

<base> and <head> are git revisions; the change is what <head> adds since its merge base with <base> (as a PR shows it).
Without <head> the working tree is compared with <base> (for a local check before a commit). In GitHub Actions the
number of findings goes to the step output "changes".
"""

import argparse
import os
import re
import subprocess
import sys

LIST = "modules/custom/v1_closed.txt"
MARK = re.compile(r"^\s*(?:--|//)\s*V1 (BEGIN|END)\b:?\s*(.*)$")
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def git(*args, check=True):
    out = subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if check and out.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)}: {out.stderr.strip()}")
    return out.stdout if out.returncode == 0 else None


def read_list(text):
    """-> (whole files, marked files) from the list's text."""
    whole, marked = [], []
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        kind, _, path = line.partition(" ")
        path = path.strip()
        if kind == "file" and path:
            whole.append(path)
        elif kind == "marked" and path:
            marked.append(path)
        else:
            raise ValueError(f"{LIST}: not understood: {raw!r}")
    return whole, marked


def blocks_of(text):
    """The V1 blocks of a file's text: [(first line, last line, name)], 1-based, the BEGIN / END lines included.
    Problems with the marks (an END without BEGIN, a BEGIN inside a block, a block never ended) -> second value."""
    blocks, problems, start, name = [], [], None, ""
    for number, line in enumerate((text or "").splitlines(), 1):
        m = MARK.match(line)
        if not m:
            continue
        if m.group(1) == "BEGIN":
            if start is not None:
                problems.append(f"line {number}: V1 BEGIN inside the block that began on line {start}")
            start, name = number, re.sub(r"\s*\(closed:.*$", "", m.group(2)).strip() or "unnamed"
        else:
            if start is None:
                problems.append(f"line {number}: V1 END without a V1 BEGIN")
                continue
            blocks.append((start, number, name))
            start = None
    if start is not None:
        problems.append(f"line {start}: V1 BEGIN ({name}) is never ended")
    return blocks, problems


def changed_lines(diff_text):
    """-> (old lines removed or changed, new lines added or changed), 1-based, from a -U0 diff of one file.
    A pure insertion (old count 0) is placed between old lines n and n+1: both are counted, so an insertion right inside
    a block's edge is seen."""
    old, new = set(), set()
    for line in diff_text.splitlines():
        m = HUNK.match(line)
        if not m:
            continue
        o_start, o_len = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
        n_start, n_len = int(m.group(3)), int(m.group(4) if m.group(4) is not None else 1)
        if o_len:
            old.update(range(o_start, o_start + o_len))
        else:
            old.update((o_start, o_start + 1))
        if n_len:
            new.update(range(n_start, n_start + n_len))
        else:
            new.update((n_start, n_start + 1))
    return old, new


def touched(blocks, lines):
    """The blocks with a changed line strictly inside them or on their BEGIN / END line."""
    return [b for b in blocks if any(b[0] <= n <= b[1] for n in lines)]


def check(base_ref, head_ref, list_text):
    """-> list of findings (strings). head_ref None = the working tree."""
    whole, marked = read_list(list_text)
    if head_ref is None:
        merge_base = base_ref
        diff_range = [merge_base]
    else:
        merge_base = git("merge-base", base_ref, head_ref).strip()
        diff_range = [merge_base, head_ref]
    names = git("diff", "--name-only", "--no-renames", *diff_range, "--").splitlines()
    findings = []
    for path in whole:
        if path in names:
            stat = git("diff", "--numstat", "--no-renames", *diff_range, "--", path).split()
            findings.append(f"`{path}` (closed file): +{stat[0] if stat else '?'} -{stat[1] if len(stat) > 1 else '?'}")
    for path in marked:
        if path not in names:
            continue
        before = git("show", f"{merge_base}:{path}", check=False)
        if head_ref is None:
            try:
                with open(path, encoding="utf-8", errors="replace") as handle:
                    after = handle.read()
            except FileNotFoundError:
                after = None
        else:
            after = git("show", f"{head_ref}:{path}", check=False)
        if after is None:
            findings.append(f"`{path}` (has V1 parts): the file is removed")
            continue
        old_blocks, _ = blocks_of(before)
        new_blocks, problems = blocks_of(after)
        for problem in problems:
            findings.append(f"`{path}`: the V1 marks are broken: {problem}")
        if before is not None and len(new_blocks) < len(old_blocks):
            findings.append(f"`{path}`: V1 blocks {len(old_blocks)} -> {len(new_blocks)} (a block's marks were taken out)")
        old_lines, new_lines = changed_lines(git("diff", "-U0", "--no-renames", *diff_range, "--", path))
        seen = set()
        for first, last, name in touched(new_blocks, new_lines):
            count = sum(1 for n in new_lines if first <= n <= last)
            findings.append(f"`{path}` V1 block \"{name}\" (now lines {first}-{last}): {count} line(s) added or changed")
            seen.add(name)
        for first, last, name in touched(old_blocks, old_lines):
            if name in seen:
                continue
            count = sum(1 for n in old_lines if first <= n <= last)
            findings.append(f"`{path}` V1 block \"{name}\" (was lines {first}-{last}): {count} line(s) removed")
    return findings


def report(findings, head_label):
    out = ["<!-- v1-closed-check -->", "## Squadmates V1 closed parts", ""]
    if not findings:
        out.append(f"Nothing closed is changed as of `{head_label}`.")
    else:
        out.append("This PR changes closed V1 parts (`modules/custom/v1_closed.txt`). That is allowed for serious bugs only "
                   "(a crash, lost items, exp or data, a squad mate that is stuck or cannot be used, an exploit) and for "
                   "what a Phoenix update needs. Small fixes and new features belong in V2. Please say in the PR why "
                   "this one is needed.")
        out.append("")
        out.extend(f"- {f}" for f in findings)
    return "\n".join(out) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("base")
    parser.add_argument("head", nargs="?")
    parser.add_argument("--list", help=f"the list to use (default: {LIST} as <base> has it, or the working tree's)")
    parser.add_argument("--output", help="write a Markdown report here")
    parser.add_argument("--strict", action="store_true", help="exit 1 when something closed changed")
    args = parser.parse_args(argv)

    if args.list:
        with open(args.list, encoding="utf-8") as handle:
            list_text = handle.read()
    else:
        # the BASE's list: a PR cannot take a file off the list to hide its own change to it
        list_text = git("show", f"{args.base}:{LIST}", check=False)
        if list_text is None:
            if not os.path.exists(LIST):
                print(f"{LIST} is not there: nothing is closed")
                return 0
            with open(LIST, encoding="utf-8") as handle:
                list_text = handle.read()
    findings = check(args.base, args.head, list_text)
    label = (args.head or "working tree")[:12]
    for f in findings:
        print("V1 CLOSED: " + f.replace("`", ""))
    print(f"{len(findings)} change(s) to closed V1 parts")
    if args.output:
        with open(args.output, "w", encoding="utf-8") as handle:
            handle.write(report(findings, label))
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as handle:
            handle.write(f"changes={len(findings)}\n")
    return 1 if (args.strict and findings) else 0


if __name__ == "__main__":
    sys.exit(main())
