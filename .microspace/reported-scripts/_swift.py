"""
Shared by swift-build and swift-test: runs SwiftPM and summarises the output, or waits for the GitHub run of the pushed commit.
"""

from __future__ import annotations

import codecs
import os
import selectors
import subprocess
import sys
import threading
import time
from dataclasses import dataclass, replace
from datetime    import datetime
from enum        import Enum
from collections.abc import Callable
from pathlib     import Path
from typing      import Self, TextIO

from _buildqueue import HEAVY, LIGHT, BuildQueue, run_in_queue
from _checkout   import CheckoutError, CheckoutRule
from _github     import POLL_SECONDS, REFUSED_EXIT, SENT_BACK_EXIT, GitHubRun

type LineCount = int

TAIL_LINES:      LineCount = 40
FAILURE_MARKERS: set[str]  = {"✘", "error:"}
# SwiftPM wraps the manifest compile in its own sandbox-exec, kept off so a run behaves the same as it did sandboxed.
SANDBOX_FLAG:    str       = "--disable-sandbox"
# Must stay under MICA's KILL_GRACE (3 s): the harness then kills this script's whole group, SwiftPM's children included
GRACE_SECONDS:   float     = 2
# After the stop, the rest of the pipe is read for this long at most: a grandchild can hold it open until the kill. GRACE_SECONDS + this stays under 3 s
DRAIN_SECONDS:   float     = 0.5
READ_BYTES:      int       = 65536


class Mode(Enum):
    GITHUB = "github"
    LOCAL  = "local"
    RUNNER = "runner"

    @classmethod
    def from_flags(cls, local: bool, runner: bool) -> Self:
        if local and runner:
            raise CheckoutError("local and runner exclude each other")
        return cls.RUNNER if runner else cls.LOCAL if local else cls.GITHUB

    def to_refusal(self, item: str | None, local_only: list[str]) -> str | None:
        """
        What is wrong with the arguments for this mode, or None
        """
        match self:
            case Mode.LOCAL if not item:
                return "item is required with local true: the run holds a build-queue slot for it"
            case Mode.GITHUB if local_only:
                return f"{', '.join(local_only)} need local true: the GitHub run builds and tests everything"
            case _:
                return None


@dataclass(frozen=True)
class SwiftRun:
    root:       Path
    scratch:    Path
    subcommand: str
    extra:      tuple[str, ...]
    item:       str = "none"
    priority:   str = "medium"
    sent_back:  Callable[[str | None], bool] | None = None

    @classmethod
    def from_environment(cls, subcommand: str, extra: tuple[str, ...], item: str = "none", priority: str = "medium",
                         root_arg: str | None = None) -> Self:
        microspace = Path(os.environ.get("MICA_MICROSPACE_ROOT") or Path(__file__).resolve().parents[2])
        # the scripts start at the microspace root, so the caller's checkout comes from MICA_CWD (173639)
        root = CheckoutRule.from_environment(microspace, root_arg).to_root()
        return cls(root=root, scratch=Path(os.environ.get("TMPDIR") or root / "tmp"),
                   subcommand=subcommand, extra=extra, item=item, priority=priority)

    def to_argv(self) -> list[str]:
        return ["swift", self.subcommand, SANDBOX_FLAG,
                "--cache-path",    str(self.scratch / "swiftpm-cache"),
                "--config-path",   str(self.scratch / "swiftpm-config"),
                "--security-path", str(self.scratch / "swiftpm-security"),
                *self.extra]

    def to_log(self) -> Path:
        return self.root / "tmp" / f"swift-{self.subcommand}.log"

    def go(self, mode: Mode) -> int:
        """
        GitHub by default; local holds a build-queue slot; runner (on a GitHub runner only) runs SwiftPM with no slot
        """
        match mode:
            case Mode.GITHUB:
                return replace(GitHubRun.from_root(self.root), sent_back=BuildQueue.from_environment(self.item, self.priority).is_sent_back).execute()
            case Mode.LOCAL:
                return self.execute()
            case Mode.RUNNER if os.environ.get("GITHUB_ACTIONS") == "true":
                return self.run()
            case _:
                print("refused: runner is for a GitHub runner only (GITHUB_ACTIONS is not true)")
                return REFUSED_EXIT

    def execute(self) -> int:
        queue = BuildQueue.from_environment(self.item, self.priority, f"swift {self.subcommand}", self.to_size())
        return run_in_queue(queue, replace(self, sent_back=queue.is_sent_back).run)

    def to_size(self) -> str:
        return LIGHT if self.subcommand == "test" else HEAVY

    def run(self) -> int:
        if not (self.root / "Package.swift").is_file():
            print(f"ERROR: no Package.swift in {self.root}", file=sys.stderr)
            return 2
        self.to_log().parent.mkdir(parents=True, exist_ok=True)

        with self.to_log().open("w", encoding="utf-8") as log:
            returncode, output = self.run_swift(log)

        lines = output.splitlines()
        print("\n".join(self.to_summary(returncode, lines)))
        if returncode == SENT_BACK_EXIT:
            print("item was sent back: build stopped, nothing to rerun")
        return returncode

    def run_swift(self, log: TextIO) -> tuple[int, str]:
        """
        SwiftPM stays in this script's process group, so the harness's group kill reaches its children too; on a signal it is ended first, then the slot is freed.
        Each line goes to the log as it arrives; on a signal the last lines are printed, so a killed run still leaves its output
        """
        proc    = subprocess.Popen(self.to_argv(), cwd=self.root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=0)
        decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        kept: list[str] = []
        done    = threading.Event()
        stopped = threading.Event()
        since   = datetime.now().astimezone().isoformat(timespec="seconds")

        def watch() -> None:
            while not done.wait(POLL_SECONDS):
                if self.sent_back and self.sent_back(since):
                    stopped.set()
                    proc.terminate()
                    return

        def take(chunk: bytes, final: bool = False) -> None:
            if text := decoder.decode(chunk, final):
                kept.append(text)
                log.write(text)
                log.flush()

        watcher = threading.Thread(target=watch, daemon=True)
        watcher.start()

        try:
            while chunk := proc.stdout.read(READ_BYTES):
                take(chunk)
            take(b"", final=True)
            proc.wait()
        except BaseException:
            done.set()
            _end(proc)
            _drain(proc, take)
            print("\n".join("".join(kept).splitlines()[-TAIL_LINES:]), flush=True)
            raise
        finally:
            done.set()
        return (SENT_BACK_EXIT if stopped.is_set() else proc.returncode), "".join(kept)

    def to_summary(self, returncode: int, lines: list[str]) -> list[str]:
        summary = [f"checkout: {self.root}", f"$ {' '.join(self.to_argv())}", f"exit code: {returncode}"]
        if failures := [line for line in lines if FAILURE_MARKERS & set(line.split())]:
            summary += [f"failures ({len(failures)}):", *failures, ""]
        if len(lines) > TAIL_LINES:
            summary.append(f"(the last {TAIL_LINES} of {len(lines)} lines; all of it is in {self.to_log()})")
        return [*summary, *lines[-TAIL_LINES:]]


def _end(proc: subprocess.Popen[bytes]) -> None:
    proc.terminate()

    try:
        proc.wait(timeout=GRACE_SECONDS)
    except subprocess.TimeoutExpired:
        proc.kill()

    proc.wait()


def _drain(proc: subprocess.Popen[bytes], take: Callable[[bytes, bool], None]) -> None:
    deadline = time.monotonic() + DRAIN_SECONDS

    with selectors.DefaultSelector() as selector:
        selector.register(proc.stdout, selectors.EVENT_READ)

        while (left := deadline - time.monotonic()) > 0 and selector.select(left):
            if not (chunk := os.read(proc.stdout.fileno(), READ_BYTES)):
                break
            take(chunk, False)

    take(b"", True)
