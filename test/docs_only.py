#!/usr/bin/env python3
"""Decide whether a change is docs only, so CI can skip the package tests and the app build.

Reads changed paths, one per line, on standard input. Exits 0 when the change is docs only,
1 when it needs the full gate. Prints the deciding reason either way.

Docs only means every path ends in `.md` or `.txt` and none sits under `Sources/`, `Tests/` or
`App/`: the Markdown under `Tests/Fixtures/` is read by the config-rendering tests, so a change
there is a code change. An empty list is not docs only; it means the diff could not be read, and
the full gate is the safe answer.

`--self-test` checks these rules and exits 0 when they hold.
"""
import sys

DOC_SUFFIXES = (".md", ".txt")
CODE_ROOTS = ("Sources/", "Tests/", "App/")


def needs_gate(path):
    """The reason this path needs the full gate, or None when it is documentation."""
    if not path.endswith(DOC_SUFFIXES):
        return f"{path} is not .md or .txt"
    if path.startswith(CODE_ROOTS):
        return f"{path} is under a code or test folder"
    return None


def classify(paths):
    """(docs_only, reason) for a list of changed paths."""
    paths = [p.strip() for p in paths if p.strip()]
    if not paths:
        return False, "no changed paths were read"
    for path in paths:
        reason = needs_gate(path)
        if reason:
            return False, reason
    return True, f"{len(paths)} documentation file(s) only"


def self_test():
    cases = [
        (["SPEC.md", "docs/DEVELOPMENT.md", ".github/pull_request_template.md"], True),
        (["LICENSE.txt"], True),
        ([], False),
        (["SPEC.md", "Sources/CroisquesseinKit/Loop/Order.swift"], False),
        (["Tests/Fixtures/source/CLAUDE.md"], False),
        (["App/Croisquessein/Notes.md"], False),
        (["test/run.sh"], False),
        ([".github/workflows/ci.yml"], False),
        (["docs/brand/mark.svg"], False),
    ]
    failed = [(paths, want) for paths, want in cases if classify(paths)[0] != want]
    for paths, want in failed:
        print(f"FAIL docs_only {paths}: expected {want}")
    print(f"docs_only self-test: {'FAILED' if failed else 'passed'} ({len(cases)} cases)")
    return 1 if failed else 0


if __name__ == "__main__":
    if "--self-test" in sys.argv[1:]:
        sys.exit(self_test())
    docs_only, reason = classify(sys.stdin.read().splitlines())
    print(f"{'docs only' if docs_only else 'full gate'}: {reason}")
    sys.exit(0 if docs_only else 1)
