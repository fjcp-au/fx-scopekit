"""
173639: the swift scripts pick the caller's checkout from MICA_CWD.
Run: python3 -m unittest -v test_worktree_checkout   (SWIFT_SCRIPTS_DIR names the scripts to test; default: this folder)
Installed as scripts/test_worktree_checkout.py, set SWIFT_SCRIPTS_DIR=.microspace/reported-scripts.
"""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS = Path(os.environ.get("SWIFT_SCRIPTS_DIR") or Path(__file__).resolve().parent).resolve()
sys.path.insert(0, str(SCRIPTS))
# the draft folder holds only the changed scripts: the unchanged ones (_buildqueue) come from the live folder
sys.path.append(str(next(parent / ".microspace" / "reported-scripts" for parent in SCRIPTS.parents
                         if (parent / ".microspace" / "reported-scripts").is_dir())))

import _swift  # noqa: E402

AGENT = "2026-12-13-014311+0800-bli-173639-engineer"


class WorktreeCheckoutTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.main = Path(folder.name).resolve()
        (self.main / "Package.swift").write_text("", encoding="utf-8")
        self.worktree = self.main / "worktrees" / "bli-173639-engineer"
        self.worktree.mkdir(parents=True)
        (self.worktree / "Package.swift").write_text("", encoding="utf-8")
        self.other = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(self.other.rmdir)

    def root_for(self, cwd: Path | None, root_arg: str | None = None) -> Path:
        env = {"MICA_MICROSPACE_ROOT": str(self.main), "MICA_AGENT": AGENT, "TMPDIR": str(self.main / "tmp")}
        if cwd is not None:
            env["MICA_CWD"] = str(cwd)
        with mock.patch.dict(os.environ, env):
            if cwd is None:
                os.environ.pop("MICA_CWD", None)
            return _swift.SwiftRun.from_environment("test", (), "none", "medium", *([root_arg] if root_arg else [])).root

    def test_inside_a_worktree_it_is_that_worktree(self) -> None:
        (self.worktree / "Sources").mkdir()
        self.assertEqual(self.root_for(self.worktree / "Sources"), self.worktree)

    def test_from_worktrees_it_is_the_agents_own_worktree(self) -> None:
        self.assertEqual(self.root_for(self.main / "worktrees"), self.worktree)

    def test_from_worktrees_with_no_worktree_is_refused_never_main(self) -> None:
        self.worktree.joinpath("Package.swift").unlink()
        self.worktree.rmdir()
        import _checkout
        with self.assertRaises(_checkout.CheckoutError):
            self.root_for(self.main / "worktrees")

    def test_at_the_root_or_under_main_it_is_main(self) -> None:
        (self.main / "Sources").mkdir()
        self.assertEqual(self.root_for(self.main), self.main)
        self.assertEqual(self.root_for(self.main / "Sources"), self.main)
        self.assertEqual(self.root_for(None), self.main)

    def test_a_root_argument_wins(self) -> None:
        self.assertEqual(self.root_for(self.main, str(self.worktree)), self.worktree)

    def test_a_working_directory_outside_the_microspace_is_refused(self) -> None:
        import _checkout
        with self.assertRaises(_checkout.CheckoutError):
            self.root_for(self.other)

    def test_a_root_argument_outside_the_checkout_and_worktrees_is_refused(self) -> None:
        import _checkout
        with self.assertRaises(_checkout.CheckoutError):
            self.root_for(self.main, str(self.other))

    def test_an_agent_name_of_dots_never_picks_main(self) -> None:
        import _checkout
        for agent in (f"{AGENT[:-len('bli-173639-engineer')]}..", "..", "a/b"):
            rule = _checkout.CheckoutRule(microspace=self.main, cwd=self.main / "worktrees", agent=agent)
            with self.assertRaises(_checkout.CheckoutError):
                rule.to_root()

    def test_from_worktrees_with_no_agent_name_is_refused(self) -> None:
        import _checkout
        rule = _checkout.CheckoutRule(microspace=self.main, cwd=self.main / "worktrees", agent=None)
        with self.assertRaises(_checkout.CheckoutError):
            rule.to_root()

    def test_a_root_argument_climbing_out_through_dots_is_judged_resolved(self) -> None:
        import _checkout
        rule = _checkout.CheckoutRule(microspace=self.main, cwd=self.main, agent=AGENT,
                                      override=self.worktree / ".." / ".." / "..")
        with self.assertRaises(_checkout.CheckoutError):
            rule.to_root()

    def test_the_summary_starts_with_the_checkout(self) -> None:
        run = _swift.SwiftRun(root=self.worktree, scratch=self.main / "tmp", subcommand="test", extra=())
        self.assertEqual(run.to_summary(0, ["ok"])[0], f"checkout: {self.worktree}")


if __name__ == "__main__":
    unittest.main()
