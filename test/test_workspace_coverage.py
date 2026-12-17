"""Exercise coverage admission and cache invalidation without starting a Swift build."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock

from workspace_coverage import cached, extract, passed


class CoverageTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.directory = Path(directory.name)
        self.inputs = dict(tree="a", suites=["InboxTests"], swift="1", xcode="1",
                           sdk="1", platform="Mac", environment="settings", command=["swift"])
        self.lines = {"Sources/Inbox.swift": [5, 7], "Sources/Borrowed.swift": [2, 4]}
        self.measure = Mock(return_value=(3, self.lines))

    def read(self, reuse=True, **changes):
        return cached(self.directory, dict(self.inputs, **changes), self.lines, reuse, self.measure)[1]

    def test_only_exact_baseline_reused(self):
        self.assertFalse(self.read(False))
        self.assertTrue(self.read())
        self.measure.assert_called_once()
        for field in self.inputs:
            with self.subTest(field=field):
                value = ["OtherTests"] if isinstance(self.inputs[field], list) else "changed"
                self.assertFalse(self.read(**{field: value}))
        self.assertFalse(self.read(False))

    def test_failure_invalidates_previous_success(self):
        self.read()
        self.measure.side_effect = RuntimeError("failed tests")
        with self.assertRaises(RuntimeError):
            self.read(False)
        self.measure.side_effect = None
        self.assertFalse(self.read())

    def test_invalid_or_incomplete_counts_never_stored(self):
        for result in [(0, self.lines), (1, {}), (2, {"Sources/Inbox.swift": [5, 7]}),
                       (1, dict(self.lines, **{"Sources/Inbox.swift": [8, 7]}))]:
            self.measure.return_value = result
            with self.assertRaises(ValueError):
                self.read()
        self.assertFalse(list(self.directory.glob("*.json")))

    def test_corrupt_entry_remeasured(self):
        self.read()
        next(self.directory.glob("*.json")).write_text("{")
        self.assertFalse(self.read())

    def test_only_own_sources_count(self):
        def file(name):
            return dict(filename=name, summary=dict(lines=dict(covered=2, count=4)))
        files = [file("/work/Sources/Inbox.swift"), file("/other/Sources/Inbox.swift"),
                 file("/work/Tests/InboxTests.swift")]
        self.assertEqual(extract(dict(data=[dict(files=files)]), Path("/work")),
                         {"Sources/Inbox.swift": [2, 4]})

    def test_incomplete_or_mismatched_runs_rejected(self):
        log = ("◇ Test run started.\n✔ Suite InboxTests passed after 1 second.\n"
               "✔ Test run with 1 test in 1 suite passed after 1 second.")
        self.assertEqual(passed(log, ["InboxTests"]), 1)
        for bad in ["", log.replace("1 test", "0 tests"), log.replace("Inbox", "Other"),
                    log + "\n◇ Test run started.", log + "\nTest test1 skipped"]:
            with self.assertRaises(ValueError):
                passed(bad, ["InboxTests"])


if __name__ == "__main__":
    unittest.main()
