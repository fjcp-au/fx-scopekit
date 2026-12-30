"""
Tests for the swift-build and swift-test scripts.
Run: uv run pytest scripts
"""

from __future__ import annotations

import os
import re
import signal
import sys
import time
from pathlib import Path
from typing  import TextIO

import pytest

SCRIPTS = Path(__file__).resolve().parents[1] / ".microspace" / "reported-scripts"
sys.path.insert(0, str(SCRIPTS))

import _swift  # noqa: E402


def make_run(tmp_path: Path, subcommand: str = "test", extra: tuple[str, ...] = ()) -> _swift.SwiftRun:
    return _swift.SwiftRun(root=tmp_path, scratch=tmp_path / "tmp", subcommand=subcommand, extra=extra)


def test_argv_disables_swiftpms_sandbox_and_keeps_caches_in_scratch(tmp_path: Path) -> None:
    argv = make_run(tmp_path, extra=("--filter", "X")).to_argv()
    assert argv[:3] == ["swift", "test", "--disable-sandbox"]
    assert argv[argv.index("--cache-path") + 1] == str(tmp_path / "tmp" / "swiftpm-cache")
    assert argv[argv.index("--config-path") + 1] == str(tmp_path / "tmp" / "swiftpm-config")
    assert argv[argv.index("--security-path") + 1] == str(tmp_path / "tmp" / "swiftpm-security")
    assert argv[-2:] == ["--filter", "X"]


def test_from_environment_uses_the_microspace_root_and_tmpdir(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("MICA_MICROSPACE_ROOT", str(tmp_path))
    monkeypatch.setenv("TMPDIR", str(tmp_path / "scratch"))
    run = _swift.SwiftRun.from_environment("build", ("--build-tests",))
    assert (run.root, run.scratch, run.extra) == (tmp_path, tmp_path / "scratch", ("--build-tests",))


def test_from_environment_falls_back_to_tmp_under_the_root(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("MICA_MICROSPACE_ROOT", str(tmp_path))
    monkeypatch.delenv("TMPDIR", raising=False)
    assert _swift.SwiftRun.from_environment("test", ()).scratch == tmp_path / "tmp"


def test_from_environment_without_a_root_is_the_scripts_microspace(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MICA_MICROSPACE_ROOT", raising=False)
    assert _swift.SwiftRun.from_environment("test", ()).root == SCRIPTS.parents[1]


def test_no_package_is_refused(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert make_run(tmp_path).execute() == 2
    assert "no Package.swift" in capsys.readouterr().err


def test_execute_logs_everything_and_summarises(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                                capsys: pytest.CaptureFixture[str]) -> None:
    (tmp_path / "Package.swift").write_text("", encoding="utf-8")
    output = "\n".join(["ok"] * 60 + ["✘ Test broken() failed", "x.swift:1: error: nope"]) + "\n"
    def fake_swift(self: _swift.SwiftRun, log: TextIO) -> tuple[int, str]:
        log.write(output)
        return 1, output

    monkeypatch.setattr(_swift.SwiftRun, "run_swift", fake_swift)
    run = make_run(tmp_path)
    assert run.execute() == 1
    shown = capsys.readouterr().out
    assert "exit code: 1" in shown
    assert "failures (2):" in shown and "✘ Test broken() failed" in shown
    assert f"the last {_swift.TAIL_LINES} of 62 lines" in shown
    assert run.to_log().read_text(encoding="utf-8") == output


def make_script_run(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, code: str) -> _swift.SwiftRun:
    (tmp_path / "Package.swift").write_text("", encoding="utf-8")
    monkeypatch.setattr(_swift.SwiftRun, "to_argv", lambda self: [sys.executable, "-u", "-c", code])
    return make_run(tmp_path)


def interrupt_soon() -> signal.Handlers:
    def raise_interrupt(signum: int, frame: object) -> None:
        raise KeyboardInterrupt

    previous = signal.signal(signal.SIGALRM, raise_interrupt)
    signal.setitimer(signal.ITIMER_REAL, 1.0)
    return previous


def test_a_clean_run_streams_to_the_log(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                        capsys: pytest.CaptureFixture[str]) -> None:
    run = make_script_run(tmp_path, monkeypatch, "print('one'); print('two')")
    assert run.run() == 0
    assert run.to_log().read_text(encoding="utf-8") == "one\ntwo\n"
    assert "exit code: 0" in capsys.readouterr().out


def test_an_interrupted_run_keeps_its_output(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                             capsys: pytest.CaptureFixture[str]) -> None:
    run      = make_script_run(tmp_path, monkeypatch, "import time; print('seen one'); print('seen two'); time.sleep(60)")
    previous = interrupt_soon()
    started  = time.monotonic()

    try:
        with pytest.raises(KeyboardInterrupt):
            run.run()
    finally:
        signal.signal(signal.SIGALRM, previous)

    assert time.monotonic() - started < 3
    assert run.to_log().read_text(encoding="utf-8") == "seen one\nseen two\n"
    assert capsys.readouterr().out.splitlines()[-2:] == ["seen one", "seen two"]


def test_a_grandchild_holding_the_pipe_does_not_stall_the_drain(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                                                capsys: pytest.CaptureFixture[str]) -> None:
    code = ("import subprocess, sys, time\n"
            "g = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(30)'])\n"
            "print('grandchild', g.pid, flush=True); time.sleep(60)")
    run      = make_script_run(tmp_path, monkeypatch, code)
    previous = interrupt_soon()
    started  = time.monotonic()

    try:
        with pytest.raises(KeyboardInterrupt):
            run.run()
    finally:
        signal.signal(signal.SIGALRM, previous)
        shown = capsys.readouterr().out

        for pid in re.findall(r"grandchild (\d+)", shown):
            os.kill(int(pid), signal.SIGKILL)

    assert time.monotonic() - started < 3
    assert "grandchild" in shown


def test_a_short_clean_run_has_no_failures_section(tmp_path: Path) -> None:
    summary = make_run(tmp_path).to_summary(0, ["passed"])
    assert summary[2] == "exit code: 0" and summary[-1] == "passed"
    assert not any(line.startswith("failures") for line in summary)


def load_main(name: str):
    import runpy
    return runpy.run_path(str(SCRIPTS / f"{name}.py"), run_name="not_main")["main"]


def test_swift_test_passes_filter_and_skip_build_through(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[tuple[str, ...]] = []
    monkeypatch.setattr(_swift.SwiftRun, "execute", lambda self: seen.append(self.extra) or 0)
    monkeypatch.setattr(sys, "argv", ["swift-test", "--filter", "Outbox", "--skip-build", "true", "--item", "051737", "--local", "true"])
    assert load_main("swift-test")() == 0
    monkeypatch.setattr(sys, "argv", ["swift-test", "--item", "051737", "--local", "true"])
    assert load_main("swift-test")() == 0
    assert seen == [("--skip-build", "--filter", "Outbox"), ()]


def test_swift_build_builds_the_tests_too(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[tuple[str, ...]] = []
    monkeypatch.setattr(_swift.SwiftRun, "execute", lambda self: seen.append((self.subcommand, *self.extra)) or 0)
    monkeypatch.setattr(sys, "argv", ["swift-build", "--item", "051737", "--local", "true"])
    assert load_main("swift-build")() == 0
    assert seen == [("build", "--build-tests")]


def test_a_local_run_stops_when_its_item_is_sent_back(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                                      capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(_swift, "POLL_SECONDS", 0.05)
    run     = make_script_run(tmp_path, monkeypatch, "import time; print('started', flush=True); time.sleep(60)")
    run     = _swift.replace(run, sent_back=lambda since: True)
    started = time.monotonic()
    assert run.run() == _swift.SENT_BACK_EXIT
    assert time.monotonic() - started < 10
    assert "item was sent back: build stopped, nothing to rerun" in capsys.readouterr().out


def test_a_local_run_goes_on_while_its_item_is_not_sent_back(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(_swift, "POLL_SECONDS", 0.05)
    run = make_script_run(tmp_path, monkeypatch, "import time; time.sleep(0.3)")
    assert _swift.replace(run, sent_back=lambda since: False).run() == 0


def test_a_local_run_that_ignores_terminate_is_killed_on_a_send_back(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(_swift, "POLL_SECONDS", 0.05)
    code    = "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); print('up', flush=True); time.sleep(60)"
    run     = _swift.replace(make_script_run(tmp_path, monkeypatch, code), sent_back=lambda since: True)
    started = time.monotonic()
    assert run.run() == _swift.SENT_BACK_EXIT == 6
    assert time.monotonic() - started < 10
