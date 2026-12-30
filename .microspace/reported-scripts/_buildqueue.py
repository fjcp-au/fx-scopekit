"""
Shared by swift-build and swift-test: claims a build slot from the macrospace's build queue, and frees it.
"""

from __future__ import annotations

import os
import re
import shutil
import signal
import subprocess
import sys
from collections.abc import Callable
from dataclasses     import dataclass
from pathlib         import Path
from typing          import Self

from _github         import SENT_BACK_EXIT

type Item = str

QUEUE_TIMEOUT = 60
HEAVY         = "2"
LIGHT         = "1"
WAITING_EXIT  = 3
FAILED_EXIT   = 4

# What build-queue prints (feat/build-queue c12a3ba, not final until its reviewer passes it): every string is here
GO_PREFIX     = "go"
GO_BY_HAND    = "go (your hand claim)"
WAITING_WORD  = "waiting"
SENT_BACK_YES = "yes"
OTHER_ITEM    = re.compile(r"^you already hold a claim for item \S+: ")

type Outcome = str

GO:      Outcome = "go"
HAND:    Outcome = "hand"
WAITING: Outcome = "waiting"
FAILED:  Outcome = "failed"


@dataclass(frozen=True)
class Claimed:
    outcome: Outcome
    said:    str

    @classmethod
    def from_reply(cls, code: int, reply: str) -> Self:
        """
        The one place that reads build-queue's words; a note about a claim for another item is dropped first
        """
        body = OTHER_ITEM.sub("", reply)

        if code != 0:
            return cls(FAILED, reply)

        match body:
            case _ if body.startswith(GO_BY_HAND): return cls(HAND, reply)
            case _ if body.startswith(GO_PREFIX):  return cls(GO, reply)
            case _ if body.startswith(WAITING_WORD): return cls(WAITING, reply)
            case _: return cls(FAILED, reply)

    @property
    def go(self) -> bool:
        return self.outcome in (GO, HAND)


@dataclass(frozen=True)
class BuildQueue:
    tool:     Path | None
    item:     Item
    priority: str
    run:      str = ""
    size:     str = HEAVY

    @classmethod
    def from_environment(cls, item: Item, priority: str, run: str = "", size: str = HEAVY) -> Self:
        # build-queue is the fx-agentic-wow release's executable on PATH; MICA_BUILD_QUEUE names another for the tests
        found = os.environ.get("MICA_BUILD_QUEUE") or shutil.which("build-queue")
        tool  = Path(found) if found else None
        return cls(tool if tool and tool.is_file() else None, item, priority, run, size)

    def claim(self) -> Claimed:
        if self.tool is None:
            return Claimed(FAILED, "no build-queue on PATH: install fx-agentic-wow (a build never runs without a claim)")

        try:
            # the label (a short command such as `swift test`) is recorded beside the item in the slot log (044547)
            label = ["--run", self.run] if self.run else []
            done  = self._run("claim", "--item", self.item, "--size", self.size, "--priority", self.priority, "--pid", str(os.getpid()), *label)
        except (OSError, subprocess.TimeoutExpired) as error:
            return Claimed(FAILED, f"build-queue did not answer: {error}")

        return Claimed.from_reply(done.returncode, (done.stdout + done.stderr).strip())

    def free(self) -> None:
        if self.tool is None:
            return

        try:
            self._run("free")
        except (OSError, subprocess.TimeoutExpired) as error:
            print(f"could not free the build claim: {error}")

    def is_sent_back(self, since: str | None) -> bool:
        """
        Whether the caller's item was sent back after `since` (an ISO time, none for any mark): build-queue holds the mark's path and format, and the item comes from MICA_AGENT. An answer that is not a plain yes is no, so a failing queue never cancels a run
        """
        if self.tool is None:
            return False

        stamp = ["--since", since] if since else []

        try:
            done = self._run("sent-back", *stamp)
        except (OSError, subprocess.TimeoutExpired):
            return False
        return done.returncode == 0 and (done.stdout.strip().splitlines() or [""])[0].strip() == SENT_BACK_YES

    def _run(self, command: str, *extra: str) -> subprocess.CompletedProcess[str]:
        argv = [str(self.tool), "--command", command, *extra]
        return subprocess.run(argv, capture_output=True, text=True, timeout=QUEUE_TIMEOUT)


def run_in_queue(queue: BuildQueue, work: Callable[[], int]) -> int:
    """
    Claim, work, and free on every way out (return, error, SIGTERM, SIGINT); a hand claim is used and left held (but freed when the item was sent back), a waiting one ends the run at once
    """
    claimed = queue.claim()

    match claimed.outcome:
        case "waiting":
            print(claimed.said)
            return WAITING_EXIT
        case "failed":
            print(f"the build queue failed: {claimed.said}")
            return FAILED_EXIT

    print(claimed.said)

    previous = {each: signal.signal(each, _raise_exit) for each in (signal.SIGTERM, signal.SIGINT)}

    result = FAILED_EXIT

    try:
        result = work()
        return result
    finally:
        for each, handler in previous.items():
            signal.signal(each, handler)

        if claimed.outcome != HAND or result == SENT_BACK_EXIT:
            queue.free()


def _raise_exit(number: int, frame: object) -> None:
    raise SystemExit(128 + number)
