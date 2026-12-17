#!/usr/bin/env python3
"""Compare scoped Swift coverage on two committed trees. See docs/WORKSPACE.md."""
import argparse
import fcntl
import hashlib
import json
import os
import platform
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DRIVE = Path.home() / "BuildDrive"
LEASE = Path.home() / ".claude/scripts/build-lease.sh"
FLAGS = ["swift", "test", "--build-system", "swiftbuild", "--enable-code-coverage"]
WIDTH = "4"


def output(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def digest(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()


def settings(env):
    developer = Path(env.get("DEVELOPER_DIR") or output("xcode-select", "-p"))
    version = plistlib.loads((developer.parent / "version.plist").read_bytes())
    return {
        "runner": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "command": FLAGS,
        "environment": digest(env),
        "platform": platform.platform(),
        "swift": output("swift", "--version", env=env, stderr=subprocess.STDOUT),
        "xcode": [str(developer), version["ProductBuildVersion"]],
        "sdk": output("xcrun", "--sdk", "macosx", "--show-sdk-build-version", env=env),
    }


def passed(log, suites):
    complete = re.findall(r"Suite (\w+) passed after", log)
    runs = re.findall(r"Test run with (\d+) tests? .*?passed after", log)
    if (not runs or not all(map(int, runs)) or set(suites) != set(complete)
            or len(runs) != log.count("Test run started.")
            or re.search(r"(Test|Suite) .* skipped", log)):
        raise ValueError(f"incomplete selection: expected {suites}, passed {complete}")
    return sum(map(int, runs))


def extract(report, root):
    counts = {}
    for unit in report["data"]:
        for file in unit["files"]:
            path = Path(file["filename"])
            if root / "Sources" in path.parents:
                lines = file["summary"]["lines"]
                counts[str(path.relative_to(root))] = [lines["covered"], lines["count"]]
    return counts


def validate(result, expected, paths):
    if (result["inputs"] != expected or result["status"] != "passed" or result["tests"] < len(expected["suites"])
            or not isinstance(result["lines"], dict) or not result["lines"]
            or result["checksum"] != digest(result["lines"])):
        raise ValueError("missing or invalid coverage")
    for path in paths:
        if path not in result["lines"]:
            raise ValueError(f"no coverage for {path}")
        covered, count = result["lines"][path]
        if not 0 <= covered <= count:
            raise ValueError(f"invalid counts for {path}")


def cached(directory, inputs, paths, reuse, measure):
    """Serialize a given key. An interrupted or failed refresh leaves no baseline."""
    key = directory / digest(inputs)
    entry = key.with_suffix(".json")
    with key.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if reuse and entry.exists():
            try:
                result = json.loads(entry.read_text())
                validate(result, inputs, paths)
                return result, True
            except (ValueError, TypeError, KeyError):
                pass
        if entry.exists():
            entry.unlink()
        tests, counts = measure()
        result = dict(status="passed", inputs=inputs, tests=tests, lines=counts, checksum=digest(counts))
        validate(result, inputs, paths)
        with tempfile.NamedTemporaryFile(mode="w", dir=directory, delete=False) as temp:
            json.dump(result, temp)
        os.replace(temp.name, entry)
        return result, False


def lease(commit):
    if os.access(LEASE, os.X_OK):
        return [LEASE, "--reason", "coverage", "--label", "workspace " + commit[:10], "--"]
    if LEASE.exists() or DRIVE.is_dir():
        raise ValueError("maintainer build lease unavailable")
    return []


def measure(commit, suites, env, log, worktrees):
    # Both sides start clean, including SwiftPM's profile directory. No profile salvage.
    tree = Path(tempfile.mkdtemp(prefix="workspace-cov-", dir=worktrees)).resolve()
    subprocess.run(["git", "worktree", "add", "-q", "--detach", tree, commit], check=True)
    try:
        prefix = lease(commit)
        pattern = r"(^|[./])(" + "|".join(suites) + r")([./]|$)"
        with log.open("w") as stream:
            subprocess.run([*prefix, *FLAGS, "--filter", pattern], cwd=tree, env=env,
                           stdout=stream, stderr=subprocess.STDOUT, check=True)
        tests = passed(log.read_text(), suites)
        budget = LEASE.with_name("test-budget.sh")
        if budget.is_file():
            subprocess.run([budget, "check", "--repo", tree, "--unit", "Croisquessein",
                            "--log", log], check=True)
        report, = (tree / ".build").glob("**/codecov/Croisquessein.json")
        return tests, extract(json.loads(report.read_text()), tree)
    finally:
        if output("git", "-C", tree, "rev-parse", "HEAD") != commit:
            raise ValueError(f"worktree moved, preserved {tree}")
        subprocess.run(["git", "worktree", "remove", tree], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="origin/master")
    parser.add_argument("--head", default="HEAD")
    parser.add_argument("--suite", action="append", required=True, help="affected existing suite, repeatable")
    parser.add_argument("--new-suite", action="append", default=[], help="added suite, repeatable")
    args = parser.parse_args()
    suites = sorted(set(args.suite + args.new_suite))
    if set(args.suite) & set(args.new_suite) or not all(re.fullmatch(r"\w+Tests", s) for s in suites):
        parser.error("use distinct Swift suite names such as InboxTests")
    os.chdir(ROOT)
    before, after = [output("git", "rev-parse", "--verify", "--end-of-options", rev + "^{commit}")
                     for rev in (args.base, args.head)]
    if output("git", "status", "--porcelain"):
        parser.error("commit the candidate first")
    if subprocess.run(["git", "merge-base", "--is-ancestor", before, after]).returncode:
        parser.error("rebase onto the requested base first")
    touched = output("git", "diff", "--no-renames", "--name-only", before, after,
                     "--", "Sources/**/*.swift").splitlines()
    if not touched:
        parser.error("no Swift source changes in range")
    for name in args.new_suite:
        found = subprocess.run(["git", "grep", "-qw", name, before, "--", "Tests/**/*.swift"])
        if found.returncode != 1:
            parser.error(f"cannot confirm {name} absent on base")
    storage = DRIVE if DRIVE.is_dir() else ROOT / "build"
    worktrees = storage / "claude-worktrees/Croisquessein_croisquessein" if storage == DRIVE else None
    if worktrees:
        worktrees.mkdir(parents=True, exist_ok=True)
    cache = storage / "scratch/croisquessein-coverage"
    cache.mkdir(parents=True, exist_ok=True)
    evidence = storage / "evidence"
    evidence.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix="workspace-coverage-", dir=evidence))
    print(run, flush=True)
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR", "DEVELOPER_DIR", "USER") if k in os.environ}
    env.update(SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=WIDTH, LANG="en_US.UTF-8")
    config = settings(env)
    results = []
    for label, commit, chosen in [("before", before, sorted(set(args.suite))), ("after", after, suites)]:
        tree = output("git", "rev-parse", commit + "^{tree}")
        paths = set(touched) & set(output("git", "ls-tree", "-r", "--name-only", tree).splitlines())
        inputs = dict(config, tree=tree, suites=chosen)
        print(label, commit, chosen, flush=True)
        data, hit = cached(cache, inputs, paths, label == "before",
                           lambda: measure(commit, chosen, env, run / (label + ".log"), worktrees))
        (run / (label + ".json")).write_text(json.dumps(dict(data, commit=commit, reused=hit), indent=2))
        print("reused" if hit else "measured", data["tests"], "tests", flush=True)
        results.append(data["lines"])
    for path in touched:
        def show(counts):
            if path not in counts:
                return "absent"
            hit, total = counts[path]
            return f"{hit}/{total} ({100 * hit / total:.1f}%)" if total else "no executable lines"
        print(path, show(results[0]), "->", show(results[1]))


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.CalledProcessError, ValueError, TypeError, KeyError) as error:
        sys.exit(f"Coverage inconclusive: {error}")
