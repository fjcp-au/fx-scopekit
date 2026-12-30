"""
Shared by swift-build and swift-test: finds or starts the GitHub run for the pushed commit, waits, prints the end of a failure's log.
Until `ci-run` exists the run goes through `gh` (021751, 020350).
"""

from __future__ import annotations

import json
import subprocess
import time
from collections.abc import Callable
from dataclasses     import dataclass
from pathlib         import Path
from typing          import Self

type Seconds = float

PASSED_EXIT:   int = 0
FAILED_EXIT:   int = 1
REFUSED_EXIT:  int = 2
WAITING_EXIT:  int = 5
# the item was sent back (034137): the run is cancelled, nothing to rerun
# a byte copy of scopekit's, so it can't import _build_slot; a test keeps the two equal. 6 in every tool (3 is the wait limit)
SENT_BACK_EXIT: int = 6
SENT_BACK_NOTE: str = "item was sent back: run cancelled, nothing to rerun"
REPO:          str = "fjcp-au/fx-scopekit"
WORKFLOW:      str = "ci.yml"
GH_COMMANDS:   frozenset[tuple[str, str]] = frozenset({("workflow", "run"), ("run", "list"), ("run", "view"), ("run", "download"), ("run", "cancel")})
GH_FLAGS:      frozenset[str] = frozenset({"--ref", "--workflow", "--commit", "--limit", "--json", "--log-failed", "--dir", "--name", "-f"})
LOG_TAIL:      int = 40
FOUND_SECONDS: Seconds = 120
WAIT_SECONDS:  Seconds = 2700
POLL_SECONDS:  Seconds = 15
RUN_FIELDS:    str = "databaseId,status,conclusion,url,headBranch,displayTitle,createdAt"

type Command = Callable[[list[str], Path], subprocess.CompletedProcess[str]]


class RunRefused(Exception): ...


def host_command(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(argv, cwd=cwd, capture_output=True, text=True, timeout=120)


@dataclass(frozen=True)
class GitHubRun:
    root:    Path
    command: Command = host_command
    sleep:   Callable[[Seconds], None] = time.sleep
    suite:   str | None = None
    tag:     str | None = None
    # asked on each poll while waiting, with the run's own start time (a mark older than the run is not about it); a yes
    # ends the wait and cancels the run (034137)
    sent_back: Callable[[str | None], bool] = lambda since: False

    @classmethod
    def from_root(cls, root: Path) -> Self:
        return cls(root=root)

    def execute(self) -> int:
        try:
            commit, branch = self.to_pushed_commit()
            print(f"checkout: {self.root}\ncommit: {commit} on {branch}")
            run = self.to_run(commit, branch)
            # a found run counts as this tool's own on the checkout's branch; until build-queue names the run on the
            # claim (032439), a found run on any other branch is left running
            run = {**run, "started": bool(run.get("started")) or run.get("headBranch") == branch}
            print(f"run: {run['url']}")
            run = self.wait_for(run)
        except RunRefused as refusal:
            print(f"refused: {refusal}")
            return REFUSED_EXIT

        if run.get("sent_back"):
            print(SENT_BACK_NOTE)
            return SENT_BACK_EXIT

        if run["status"] != "completed":
            print(f"still running after {WAIT_SECONDS:.0f} s: {run['url']}\nrun the same tool again to keep waiting for it")
            return WAITING_EXIT

        print(f"run {run['conclusion']}: {run['url']}")
        if run["conclusion"] == "success":
            return PASSED_EXIT

        if run["conclusion"] == "cancelled":
            print("the run was cancelled, usually replaced by a newer run on the same branch: run the same tool again")
            return WAITING_EXIT

        print(self.to_failure_log(run))
        return FAILED_EXIT

    def to_pushed_commit(self) -> tuple[str, str]:
        """
        The commit GitHub will build: refuses uncommitted work, and a commit that is not the tip of a pushed branch
        """
        if changes := self.git("status", "--porcelain", "--untracked-files=no").strip():
            raise RunRefused(f"uncommitted changes, commit and push them first:\n{changes}")

        commit = self.git("rev-parse", "HEAD").strip()
        if self.tag:
            return commit, self.to_tag_ref(commit)

        tips   = [name.removeprefix("origin/")
                  for name in self.git("for-each-ref", "--points-at", "HEAD", "--format=%(refname:short)", "refs/remotes/origin").split()
                  if name not in ("origin", "origin/HEAD")]
        if not tips:
            raise RunRefused(f"{commit[:7]} is not pushed as the tip of a branch on origin: push it first")
        return commit, tips[0]

    def to_tag_ref(self, commit: str) -> str:
        """
        A tag on origin that points at the commit, as the ref to dispatch
        """
        listed = self.git("ls-remote", "--tags", "origin", f"refs/tags/{self.tag}*").splitlines()
        points = {line.split()[0] for line in listed if line.split()[-1] in (f"refs/tags/{self.tag}", f"refs/tags/{self.tag}^{{}}")}
        if commit not in points:
            raise RunRefused(f"the tag {self.tag} is not on origin at {commit[:7]}: push it first")
        return self.tag

    def download(self, run: dict[str, object], destination: Path, name: str | None = None) -> None:
        """
        The run's artifacts (just the one called name, when given), into the destination folder
        """
        only = ["--name", name] if name else []
        self.gh("run", "download", str(run["databaseId"]), *only, "--dir", str(destination))

    def to_run(self, commit: str, branch: str) -> dict[str, object]:
        if found := self.find(commit):
            return found

        suite = ["-f", f"suite={self.suite}"] if self.suite else []
        self.gh("workflow", "run", WORKFLOW, "--ref", branch, *suite)
        deadline = time.monotonic() + FOUND_SECONDS

        while time.monotonic() < deadline:
            self.sleep(POLL_SECONDS)
            if found := self.find(commit):
                return {**found, "started": True}
        raise RunRefused(f"no run of {WORKFLOW} appeared for {commit[:7]} within {FOUND_SECONDS:.0f} s")

    def find(self, commit: str) -> dict[str, object] | None:
        runs = json.loads(self.gh("run", "list", "--workflow", WORKFLOW, "--commit", commit, "--limit", "5", "--json", RUN_FIELDS))
        return next((each for each in runs if each["conclusion"] != "cancelled" and self.is_wanted(each)), None)

    def is_wanted(self, run: dict[str, object]) -> bool:
        """
        A run on the tag when one is named, and of the suite when one is named: ci.yml's run-name carries `[suite]`
        """
        on_tag   = self.tag is None or run.get("headBranch") == self.tag
        in_suite = self.suite is None or f"[{self.suite}]" in str(run.get("displayTitle", ""))
        return on_tag and in_suite

    def wait_for(self, run: dict[str, object]) -> dict[str, object]:
        deadline = time.monotonic() + WAIT_SECONDS
        started  = bool(run.get("started"))

        while run["status"] != "completed" and time.monotonic() < deadline:
            self.sleep(POLL_SECONDS)
            if self.sent_back(str(run["createdAt"]) if run.get("createdAt") else None):
                return self.cancelled(run, started)
            run = json.loads(self.gh("run", "view", str(run["databaseId"]), "--json", RUN_FIELDS))
        return run

    def cancelled(self, run: dict[str, object], started: bool) -> dict[str, object]:
        """
        The run, cancelled on GitHub as its item was sent back; a cancel that fails is said, and the run ends on its own.
        A run this tool did not start is cancelled only on the checkout's own branch (marked started by execute)
        """
        if not started:
            print(f"the run {run['url']} was not started by this tool, nor on this checkout's branch: left running")
            return {**run, "sent_back": True}
        try:
            self.gh("run", "cancel", str(run["databaseId"]))
        except RunRefused as refusal:
            print(f"the run could not be cancelled, it ends on its own: {refusal}")
        return {**run, "sent_back": True}

    def to_failure_log(self, run: dict[str, object]) -> str:
        lines = self.gh("run", "view", str(run["databaseId"]), "--log-failed", check=False).splitlines()
        return "\n".join([f"the last {min(LOG_TAIL, len(lines))} of {len(lines)} failed-step lines:", *lines[-LOG_TAIL:]])

    def git(self, *args: str) -> str:
        return self.call(["git", *args])

    def gh(self, *args: str, check: bool = True) -> str:
        self.to_checked(args)
        return self.call(["gh", *args, "--repo", REPO], check)

    def to_checked(self, args: tuple[str, ...]) -> None:
        if tuple(args[:2]) not in GH_COMMANDS:
            raise RunRefused(f"gh {' '.join(args[:2])} is not allowed: only {WORKFLOW} runs of {REPO} are dispatched and read")

        for place, each in enumerate(args):
            if each == "-f" and not (args[place + 1:place + 2] and args[place + 1].startswith("suite=")):
                raise RunRefused("only the suite input may be passed")

        flags = [each for each in args[2:] if each.startswith("-")]
        if (bad := [each for each in flags if each not in GH_FLAGS]):
            raise RunRefused(f"gh argument {bad[0]} is not allowed")

        if args[:2] == ("workflow", "run") and args[2:3] != (WORKFLOW,):
            raise RunRefused(f"only the workflow {WORKFLOW} may be dispatched")

        if "--workflow" in args and args[args.index("--workflow") + 1] != WORKFLOW:
            raise RunRefused(f"only the workflow {WORKFLOW} may be read")

    def call(self, argv: list[str], check: bool = True) -> str:
        try:
            done = self.command(argv, self.root)
        except (OSError, subprocess.TimeoutExpired) as error:
            raise RunRefused(f"{' '.join(argv[:3])} could not run: {error}") from error

        if check and done.returncode != 0:
            raise RunRefused(f"{' '.join(argv[:3])} failed ({done.returncode}): {(done.stderr or done.stdout).strip()}")
        return done.stdout
