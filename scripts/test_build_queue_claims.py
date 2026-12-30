"""
Tests for the build-queue claim and free of the staged swift-build and swift-test scripts.
Run: uv run pytest scripts
"""

from __future__ import annotations

import os
import signal
import subprocess
import sys
import threading
from pathlib import Path

import pytest

STAGED = Path(__file__).resolve().parents[1] / ".microspace" / "reported-scripts"
sys.path.insert(0, str(STAGED))

import _buildqueue as _queue  # noqa: E402
import _swift  # noqa: E402

AGENT = "2026-12-06-001711+0800-engineer"

STUB = f"""#!{sys.executable}
import os, sys, time
from pathlib import Path
command = sys.argv[sys.argv.index("--command") + 1]
with Path(os.environ["STUB_LOG"]).open("a") as log:
    log.write(" ".join(sys.argv[1:]) + "\\n")
if os.environ.get("STUB_ENVLOG"):
    Path(os.environ["STUB_ENVLOG"]).write_text(os.environ.get("MICA_AGENT", "-") + " " + os.environ.get("MICA_MICROSPACE_ROOT", "-"))
if os.environ.get("STUB_SLEEP") == command:
    time.sleep(5)
match command:
    case "sent-back": print(os.environ.get("STUB_SENT_BACK", "no")); sys.exit(int(os.environ.get("STUB_CODE", "0")))
    case "claim": print(os.environ.get("STUB_CLAIM", "go")); sys.exit(int(os.environ.get("STUB_CODE", "0")))
"""


@pytest.fixture
def stub(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    tool = tmp_path / "build-queue.py"
    tool.write_text(STUB, encoding="utf-8")
    tool.chmod(0o755)
    log = tmp_path / "log"
    log.write_text("", encoding="utf-8")
    monkeypatch.setenv("MICA_BUILD_QUEUE", str(tool))
    monkeypatch.setenv("STUB_LOG", str(log))
    monkeypatch.setenv("MICA_AGENT", AGENT)
    monkeypatch.setenv("MICA_MICROSPACE_ROOT", str(tmp_path))
    (tmp_path / ".microspace").mkdir()
    (tmp_path / ".microspace" / "config.toml").write_text('[mail]\naddress = "scki"\n', encoding="utf-8")
    return log


def calls(log: Path) -> list[str]:
    return [" ".join(line.split()[1:]) for line in log.read_text(encoding="utf-8").splitlines()]


def queue(item: str = "130128", priority: str = "high") -> _queue.BuildQueue:
    return _queue.BuildQueue.from_environment(item, priority)


def test_claim_passes_item_heavy_size_priority_and_own_pid(stub: Path) -> None:
    assert _queue.run_in_queue(queue(), lambda: 0) == 0
    claim = next(each for each in calls(stub) if each.startswith("claim"))
    assert claim == f"claim --item 130128 --size 2 --priority high --pid {os.getpid()}"


@pytest.mark.parametrize("item", ["130128,091124", "130128,091124,051737", "none"])
def test_claim_passes_an_item_list_as_one_argument(stub: Path, item: str) -> None:
    assert _queue.run_in_queue(queue(item), lambda: 0) == 0
    claim = next(each for each in calls(stub) if each.startswith("claim"))
    assert claim == f"claim --item {item} --size 2 --priority high --pid {os.getpid()}"


def test_the_tool_can_import_the_helpers_beside_it(stub: Path, tmp_path: Path) -> None:
    (tmp_path / "_helper.py").write_text("WORD = 'go'\n", encoding="utf-8")
    tool = tmp_path / "build-queue.py"
    tool.write_text(f"#!{sys.executable} -s\nimport sys\nfrom _helper import WORD\nprint(WORD)\n", encoding="utf-8")
    tool.chmod(0o755)
    assert _queue.BuildQueue.from_environment("044547", "high").claim().outcome == _queue.GO


def test_claim_passes_the_run_label_as_one_argument(stub: Path) -> None:
    assert _queue.run_in_queue(_queue.BuildQueue.from_environment("044547", "high", "swift test"), lambda: 0) == 0
    claim = next(each for each in calls(stub) if each.startswith("claim"))
    assert claim.endswith("--run swift test")


def test_execute_labels_the_claim_with_the_swift_command(stub: Path, tmp_path: Path) -> None:
    run = _swift.SwiftRun(root=tmp_path, scratch=tmp_path, subcommand="build", extra=(), item="051737", priority="top")
    run.execute()
    assert next(each for each in calls(stub) if each.startswith("claim")).endswith("--run swift build")


def test_free_after_the_work_with_its_exit_code(stub: Path) -> None:
    assert _queue.run_in_queue(queue(), lambda: 7) == 7
    assert calls(stub)[-1] == "free"


def test_free_when_the_work_fails(stub: Path) -> None:
    def broken() -> int:
        raise RuntimeError("boom")

    with pytest.raises(RuntimeError):
        _queue.run_in_queue(queue(), broken)

    assert calls(stub)[-1] == "free"


@pytest.mark.parametrize("sent", [signal.SIGTERM, signal.SIGINT])
def test_free_on_a_signal(stub: Path, sent: signal.Signals) -> None:
    def killed() -> int:
        os.kill(os.getpid(), sent)
        return 0

    with pytest.raises(SystemExit) as stopped:
        _queue.run_in_queue(queue(), killed)

    assert stopped.value.code == 128 + sent
    assert calls(stub)[-1] == "free"


def test_signal_handlers_are_put_back(stub: Path) -> None:
    before = signal.getsignal(signal.SIGTERM)
    _queue.run_in_queue(queue(), lambda: 0)
    assert signal.getsignal(signal.SIGTERM) == before


def test_waiting_stops_at_once_without_work_or_free(stub: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("STUB_CLAIM", "waiting (1 ahead): end your turn: mail wakes you when your slot is free")
    ran = []
    assert _queue.run_in_queue(queue(), lambda: ran.append(1) or 0) == _queue.WAITING_EXIT
    assert ran == []
    assert "waiting (1 ahead)" in capsys.readouterr().out
    assert not any(each == "free" for each in calls(stub))


def test_a_hand_claim_is_used_and_left_held(stub: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("STUB_CLAIM", _queue.GO_BY_HAND)
    assert _queue.run_in_queue(queue(), lambda: 0) == 0
    assert "free" not in calls(stub)
    assert "your hand claim" in capsys.readouterr().out


def test_a_hand_claim_is_freed_when_the_item_was_sent_back(stub: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("STUB_CLAIM", _queue.GO_BY_HAND)
    assert _queue.run_in_queue(queue(), lambda: 6) == 6
    assert "free" in calls(stub)


def test_a_first_line_that_is_not_exactly_yes_is_no(stub: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("STUB_SENT_BACK", "yesterday")
    assert queue().is_sent_back(None) is False


def test_a_plain_go_is_not_a_hand_claim(stub: Path) -> None:
    assert queue().claim().outcome == _queue.GO


@pytest.mark.parametrize("reply, outcome", [
    ("go",                                                         _queue.GO),
    ("go (your hand claim)",                                       _queue.HAND),
    ("you already hold a claim for item 051737: go",               _queue.GO),
    ("you already hold a claim for item 051737: go (your hand claim)", _queue.HAND),
    ("you already hold a claim for item 051737: waiting (2 ahead)", _queue.WAITING),
    ("waiting (0 ahead): end your turn",                           _queue.WAITING),
    ("ERROR: no macrospace",                                       _queue.FAILED),
    ("",                                                           _queue.FAILED),
])
def test_the_reply_is_read_in_one_place(reply: str, outcome: str) -> None:
    assert _queue.Claimed.from_reply(0, reply).outcome == outcome


def test_a_nonzero_exit_is_a_failure_whatever_it_says() -> None:
    assert _queue.Claimed.from_reply(1, "go").outcome == _queue.FAILED


def test_a_granted_claim_is_taken_built_and_freed(stub: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("STUB_CLAIM", "go")
    assert _queue.run_in_queue(queue(), lambda: 0) == 0
    assert [each.split()[0] for each in calls(stub)] == ["claim", "free"]


def test_a_claim_for_another_item_still_builds_and_frees(stub: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("STUB_CLAIM", "you already hold a claim for item 999999: go")
    assert _queue.run_in_queue(queue(), lambda: 0) == 0
    assert calls(stub)[-1] == "free"


def test_a_hand_claim_for_another_item_still_builds_and_is_left_held(stub: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("STUB_CLAIM", "you already hold a claim for item 999999: go (your hand claim)")
    assert _queue.run_in_queue(queue(), lambda: 0) == 0
    assert "free" not in calls(stub)


def test_a_queue_that_does_not_answer_fails_the_claim(stub: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("STUB_SLEEP", "claim")
    monkeypatch.setattr(_queue, "QUEUE_TIMEOUT", 0.5)
    assert _queue.run_in_queue(queue(), lambda: 0) == _queue.FAILED_EXIT
    assert "did not answer" in capsys.readouterr().out


def test_a_free_that_times_out_keeps_the_works_exit_code(stub: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("STUB_SLEEP", "free")
    monkeypatch.setattr(_queue, "QUEUE_TIMEOUT", 0.5)
    assert _queue.run_in_queue(queue(), lambda: 7) == 7
    assert "could not free" in capsys.readouterr().out


def test_without_the_tool_the_run_fails_and_builds_nothing(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("MICA_BUILD_QUEUE", str(tmp_path / "missing.py"))
    monkeypatch.setenv("MICA_AGENT", AGENT)
    ran = []
    assert _queue.run_in_queue(queue(), lambda: ran.append(1) or 0) == _queue.FAILED_EXIT
    assert not ran
    assert "no build-queue on PATH" in capsys.readouterr().out


def test_an_error_from_the_queue_is_not_waiting(stub: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setenv("STUB_CLAIM", "ERROR: queues.toml: bad limit")
    monkeypatch.setenv("STUB_CODE", "1")
    assert _queue.run_in_queue(queue(), lambda: 0) == _queue.FAILED_EXIT
    assert "the build queue failed: ERROR" in capsys.readouterr().out
    assert "free" not in calls(stub)


def test_the_queue_child_gets_the_agent_and_the_microspace(stub: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    seen = tmp_path / "env"
    monkeypatch.setenv("STUB_ENVLOG", str(seen))
    _queue.run_in_queue(queue(), lambda: 0)
    assert seen.read_text(encoding="utf-8") == f"{AGENT} {tmp_path}"


def test_the_grace_is_under_the_harnesss_kill_grace() -> None:
    assert _swift.GRACE_SECONDS < 3


def test_a_signal_ends_swiftpm_in_the_scripts_own_group_before_the_slot_is_freed(stub: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    fake = tmp_path / "bin"
    fake.mkdir()
    grandchild = tmp_path / "swift.pid"
    (fake / "swift").write_text(f"#!/bin/sh\necho $$ > {grandchild}\nexec sleep 300\n", encoding="utf-8")
    (fake / "swift").chmod(0o755)
    (tmp_path / "Package.swift").write_text("", encoding="utf-8")
    monkeypatch.setenv("PATH", f"{fake}{os.pathsep}{os.environ['PATH']}")
    started = []
    real    = subprocess.Popen
    monkeypatch.setattr(subprocess, "Popen", lambda *a, **k: started.append(k) or real(*a, **k))
    run = _swift.SwiftRun(root=tmp_path, scratch=tmp_path, subcommand="build", extra=(), item="051737", priority="top")
    timer = threading.Timer(1.0, os.kill, (os.getpid(), signal.SIGTERM))
    timer.start()

    with pytest.raises(SystemExit) as stopped:
        run.execute()

    timer.cancel()
    pid = int(grandchild.read_text(encoding="utf-8"))
    assert stopped.value.code == 128 + signal.SIGTERM
    assert calls(stub)[-1] == "free"
    assert not started[0].get("start_new_session")

    with pytest.raises(ProcessLookupError):
        os.kill(pid, 0)


def test_execute_wraps_the_swift_run_in_the_queue(stub: Path, tmp_path: Path) -> None:
    run = _swift.SwiftRun(root=tmp_path, scratch=tmp_path, subcommand="build", extra=(), item="051737", priority="top")
    assert run.execute() == 2  # no Package.swift in the root, but the claim came first and the free after
    assert calls(stub)[0].startswith("claim --item 051737 --size 2 --priority top")
    assert calls(stub)[-1] == "free"


def test_a_test_run_claims_one_slot(stub: Path, tmp_path: Path) -> None:
    run = _swift.SwiftRun(root=tmp_path, scratch=tmp_path, subcommand="test", extra=(), item="073428", priority="top")
    run.execute()
    assert calls(stub)[0].startswith("claim --item 073428 --size 1 --priority top")


def test_a_queue_claims_the_size_it_is_given(stub: Path) -> None:
    _queue.run_in_queue(_queue.BuildQueue.from_environment("073428", "high", "", _queue.LIGHT), lambda: 0)
    assert calls(stub)[0].startswith("claim --item 073428 --size 1 --priority high")


@pytest.mark.parametrize(("said", "code", "expected"), [("yes", "0", True), ("no", "0", False), ("yes", "1", False), ("", "0", False)])
def test_sent_back_is_yes_only_for_a_plain_yes(stub: Path, monkeypatch: pytest.MonkeyPatch, said: str, code: str, expected: bool) -> None:
    monkeypatch.setenv("STUB_SENT_BACK", said)
    monkeypatch.setenv("STUB_CODE", code)
    assert queue().is_sent_back("2026-12-30T14:00:00+11:00") is expected
    assert calls(stub)[0] == "sent-back --since 2026-12-30T14:00:00+11:00"


def test_sent_back_without_a_time_asks_with_no_since(stub: Path) -> None:
    queue().is_sent_back(None)
    assert calls(stub)[0] == "sent-back"


def test_sent_back_is_no_without_a_build_queue(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("MICA_BUILD_QUEUE", "")
    monkeypatch.setattr(_queue.shutil, "which", lambda name: None)
    assert queue().is_sent_back(None) is False


def test_sent_back_is_no_when_the_tool_cannot_run(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    tool = tmp_path / "build-queue.py"
    tool.write_text("#!/nonexistent/interpreter\n", encoding="utf-8")
    tool.chmod(0o755)
    monkeypatch.setenv("MICA_BUILD_QUEUE", str(tool))
    assert queue().is_sent_back(None) is False
