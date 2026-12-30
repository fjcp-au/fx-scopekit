"""
Tests for the GitHub mode of the swift-build and swift-test scripts (the run for the pushed commit, and the three modes).
Run: uv run pytest scripts
"""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[1] / ".microspace" / "reported-scripts"
sys.path.insert(0, str(SCRIPTS))

import _github  # noqa: E402
import _swift   # noqa: E402

COMMIT = "a" * 40
DONE   = {"databaseId": 7, "status": "completed", "conclusion": "success", "url": "https://github.com/x/y/actions/runs/7"}
BUSY   = {**DONE, "status": "in_progress", "conclusion": None}
FAILED = {**DONE, "conclusion": "failure"}
CANCEL = {**DONE, "conclusion": "cancelled"}


class FakeHost:
    """
    Answers git and gh from a table of replies, keyed by the arguments; lists of replies are taken in turn
    """

    def __init__(self, dirty: str = "", tips: str = "origin\norigin/HEAD\norigin/feat/x", **replies: object) -> None:
        self.calls:   list[list[str]] = []
        self.replies: dict[str, list[tuple[int, str]]] = {
            "status":   [(0, dirty)],
            "rev-parse": [(0, COMMIT + "\n")],
            "for-each-ref": [(0, tips)],
        }
        for key, value in replies.items():
            self.replies[key.replace("_", " ")] = [(0, json.dumps(each)) if not isinstance(each, tuple) else each
                                                   for each in (value if isinstance(value, list) else [value])]

    def __call__(self, argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
        self.calls.append(argv)
        key     = argv[1] if argv[0] == "git" else " ".join(argv[1:3])
        key     = key if key in self.replies else key.replace("-", " ")
        queue   = self.replies[key]
        code, out = queue.pop(0) if len(queue) > 1 else queue[0]
        return subprocess.CompletedProcess(argv, code, out, out if code else "")

    def ran(self, *words: str) -> bool:
        return any(list(words) == call[1:1 + len(words)] for call in self.calls)


def make(host: FakeHost, tmp_path: Path) -> _github.GitHubRun:
    return _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None)


def test_a_finished_run_of_the_commit_is_reported_without_starting_one(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(run_list=[[DONE]])
    assert make(host, tmp_path).execute() == 0
    assert not host.ran("workflow", "run")
    assert f"commit: {COMMIT} on feat/x" in capsys.readouterr().out


def test_no_run_starts_one_on_the_branch_and_waits_for_it(tmp_path: Path) -> None:
    host = FakeHost(run_list=[[], [BUSY]], run_view=[BUSY, DONE], workflow_run=(0, ""))
    assert make(host, tmp_path).execute() == 0
    assert ["gh", "workflow", "run", "ci.yml", "--ref", "feat/x", "--repo", "fjcp-au/fx-scopekit"] in host.calls


def test_a_cancelled_run_is_not_reused(tmp_path: Path) -> None:
    host = FakeHost(run_list=[[CANCEL]], workflow_run=(0, ""))
    run  = make(host, tmp_path)
    assert run.find(COMMIT) is None


def test_a_failed_run_prints_the_end_of_its_log_and_exits_1(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    log  = "\n".join(f"line {number}" for number in range(100))
    host = FakeHost(run_list=[[FAILED]], run_view=(0, log))
    assert make(host, tmp_path).execute() == 1
    out  = capsys.readouterr().out
    assert "run failure:" in out and "line 99" in out and "line 59" not in out and "last 40 of 100" in out


def test_a_run_cancelled_while_waiting_says_so_and_exits_5(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(run_list=[[BUSY]], run_view=(0, json.dumps(CANCEL)))
    assert make(host, tmp_path).execute() == 5
    assert "replaced by a newer run" in capsys.readouterr().out


def test_a_run_still_going_at_the_cap_exits_5(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(_github, "WAIT_SECONDS", 0)
    host = FakeHost(run_list=[[BUSY]])
    assert make(host, tmp_path).execute() == 5
    assert "run the same tool again" in capsys.readouterr().out


def test_uncommitted_work_is_refused_and_named(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(dirty=" M Sources/A.swift\n")
    assert make(host, tmp_path).execute() == 2
    out  = capsys.readouterr().out
    assert "uncommitted" in out and "Sources/A.swift" in out
    assert not host.ran("workflow", "run")


def test_a_commit_that_is_no_branch_tip_on_origin_is_refused(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(tips="origin\norigin/HEAD\n")
    assert make(host, tmp_path).execute() == 2
    assert "not pushed" in capsys.readouterr().out


def test_a_run_that_never_appears_is_refused(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(_github, "FOUND_SECONDS", 0)
    host = FakeHost(run_list=[[]], workflow_run=(0, ""))
    assert make(host, tmp_path).execute() == 2
    assert "no run of ci.yml appeared" in capsys.readouterr().out


def test_a_failing_gh_is_refused_with_its_words(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(run_list=[(1, "gh: not logged in")])
    assert make(host, tmp_path).execute() == 2
    assert "not logged in" in capsys.readouterr().out


def test_a_missing_gh_is_refused(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    def gone(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
        raise FileNotFoundError("gh")
    assert _github.GitHubRun(root=tmp_path, command=gone).execute() == 2
    assert "could not run" in capsys.readouterr().out


def test_the_host_command_runs_in_the_root(tmp_path: Path) -> None:
    done = _github.host_command([sys.executable, "-c", "import os; print(os.getcwd())"], tmp_path)
    assert Path(done.stdout.strip()).resolve() == tmp_path.resolve()


def test_from_root_keeps_the_root(tmp_path: Path) -> None:
    assert _github.GitHubRun.from_root(tmp_path).root == tmp_path


def test_the_modes_come_from_the_flags() -> None:
    assert _swift.Mode.from_flags(False, False) is _swift.Mode.GITHUB
    assert _swift.Mode.from_flags(True, False)  is _swift.Mode.LOCAL
    assert _swift.Mode.from_flags(False, True)  is _swift.Mode.RUNNER
    with pytest.raises(_swift.CheckoutError):
        _swift.Mode.from_flags(True, True)


def test_local_needs_an_item_and_github_refuses_local_only_arguments() -> None:
    assert "item" in _swift.Mode.LOCAL.to_refusal(None, [])
    assert _swift.Mode.LOCAL.to_refusal("051737", ["filter"]) is None
    assert "filter, skip-build need local true" in _swift.Mode.GITHUB.to_refusal(None, ["filter", "skip-build"])
    assert _swift.Mode.GITHUB.to_refusal(None, []) is None
    assert _swift.Mode.RUNNER.to_refusal(None, ["filter"]) is None


def test_go_picks_github_local_or_runner(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    run = _swift.SwiftRun(root=tmp_path, scratch=tmp_path / "tmp", subcommand="test", extra=())
    monkeypatch.setattr(_github.GitHubRun, "execute", lambda self: 11)
    monkeypatch.setattr(_swift.SwiftRun, "execute", lambda self: 12)
    monkeypatch.setattr(_swift.SwiftRun, "run", lambda self: 13)
    assert run.go(_swift.Mode.GITHUB) == 11
    assert run.go(_swift.Mode.LOCAL) == 12

    monkeypatch.delenv("GITHUB_ACTIONS", raising=False)
    assert run.go(_swift.Mode.RUNNER) == 2 and "GitHub runner only" in capsys.readouterr().out
    monkeypatch.setenv("GITHUB_ACTIONS", "true")
    assert run.go(_swift.Mode.RUNNER) == 13


def load_main(name: str):
    import runpy
    return runpy.run_path(str(SCRIPTS / f"{name}.py"), run_name="not_main")["main"]


@pytest.mark.parametrize("name", ["swift-test", "swift-build"])
def test_the_scripts_default_to_github_and_local_needs_an_item(name: str, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(_swift.SwiftRun, "go", lambda self, mode: {"github": 21, "local": 22, "runner": 23}[mode.value])
    monkeypatch.setattr(sys, "argv", [name])
    assert load_main(name)() == 21
    monkeypatch.setattr(sys, "argv", [name, "--runner", "true"])
    assert load_main(name)() == 23
    monkeypatch.setattr(sys, "argv", [name, "--local", "true"])
    assert load_main(name)() == 2 and "item is required" in capsys.readouterr().out
    monkeypatch.setattr(sys, "argv", [name, "--local", "true", "--runner", "true"])
    assert load_main(name)() == 2 and "exclude each other" in capsys.readouterr().err


def test_swift_test_on_github_refuses_a_filter_and_skip_build(monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(sys, "argv", ["swift-test", "--filter", "Outbox", "--skip-build", "true"])
    assert load_main("swift-test")() == 2
    assert "filter, skip-build need local true" in capsys.readouterr().out


def test_every_gh_call_names_the_fixed_repo(tmp_path: Path) -> None:
    host = FakeHost(run_list=[[], [DONE]], workflow_run=(0, ""))
    make(host, tmp_path).execute()
    gh_calls = [call for call in host.calls if call[0] == "gh"]
    assert gh_calls and all(call[-2:] == ["--repo", "fjcp-au/fx-scopekit"] for call in gh_calls)
    assert all("ci.yml" in call for call in gh_calls if call[1] == "workflow")


@pytest.mark.parametrize("args", [
    ("repo", "delete", "x"),
    ("api", "/user"),
    ("workflow", "run", "other.yml", "--ref", "main"),
    ("workflow", "run", "ci.yml", "--repo", "evil/repo"),
    ("run", "list", "--workflow", "other.yml"),
    ("run", "list", "-R", "evil/repo"),
    ("run", "view", "7", "--web"),
    ("run", "delete", "7"),
])
def test_gh_refuses_another_repo_workflow_command_or_argument(args: tuple[str, ...], tmp_path: Path) -> None:
    host = FakeHost()
    with pytest.raises(_github.RunRefused):
        make(host, tmp_path).gh(*args)
    assert host.calls == []


@pytest.mark.parametrize("name", ["swift-test", "swift-build"])
@pytest.mark.parametrize("flag", ["--repo", "--workflow", "--gh-args", "--ref"])
def test_the_scripts_take_no_repo_workflow_or_gh_argument(name: str, flag: str, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]) -> None:
    monkeypatch.setattr(sys, "argv", [name, flag, "x"])
    with pytest.raises(SystemExit) as stopped:
        load_main(name)()
    assert stopped.value.code == 2 and "unrecognized arguments" in capsys.readouterr().err


def test_a_tag_on_origin_at_head_is_the_ref(tmp_path: Path) -> None:
    done = {**DONE, "headBranch": "v1", "displayTitle": "ci [release]"}
    host = FakeHost(ls_remote=(0, f"{COMMIT}\trefs/tags/v1\n"), run_list=[[], [done]], workflow_run=(0, ""))
    run  = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, tag="v1", suite="release")
    assert run.execute() == 0
    assert ["gh", "workflow", "run", "ci.yml", "--ref", "v1", "-f", "suite=release", "--repo", "fjcp-au/fx-scopekit"] in host.calls


def test_a_tag_not_on_origin_at_head_is_refused(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(ls_remote=(0, "b" * 40 + "\trefs/tags/v1\n"))
    run  = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, tag="v1")
    assert run.execute() == 2 and "not on origin" in capsys.readouterr().out


def test_no_suite_input_is_passed_unless_named(tmp_path: Path) -> None:
    host = FakeHost(run_list=[[], [DONE]], workflow_run=(0, ""))
    make(host, tmp_path).execute()
    assert not any("-f" in call for call in host.calls)


def test_only_the_suite_input_may_be_passed(tmp_path: Path) -> None:
    with pytest.raises(_github.RunRefused):
        make(FakeHost(), tmp_path).gh("workflow", "run", "ci.yml", "--ref", "main", "-f", "evil=1")


def test_a_finished_check_run_does_not_stand_for_the_release_on_the_tag(tmp_path: Path) -> None:
    check   = {**DONE, "databaseId": 5, "headBranch": "feat/x", "displayTitle": "ci [check]"}
    release = {**DONE, "databaseId": 9, "headBranch": "v1", "displayTitle": "ci [release]"}
    host    = FakeHost(ls_remote=(0, f"{COMMIT}\trefs/tags/v1\n"), run_list=[[check], [check, release]], workflow_run=(0, ""))
    run     = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, tag="v1", suite="release")
    assert run.to_run(COMMIT, "v1")["databaseId"] == 9
    assert host.ran("workflow", "run")


def test_a_suite_matches_only_its_own_title(tmp_path: Path) -> None:
    host = FakeHost(run_list=[[{**DONE, "headBranch": "feat/x", "displayTitle": "ci [check]"}]])
    assert _github.GitHubRun(root=tmp_path, command=host, suite="check").find(COMMIT) is not None
    assert _github.GitHubRun(root=tmp_path, command=host, suite="release").find(COMMIT) is None


@pytest.mark.parametrize("extra", [("-f", "suite=x", "-f", "evil=1"), ("-f",)])
def test_every_f_input_is_checked_and_a_trailing_one_is_refused(extra: tuple[str, ...], tmp_path: Path) -> None:
    with pytest.raises(_github.RunRefused):
        make(FakeHost(), tmp_path).gh("workflow", "run", "ci.yml", "--ref", "main", *extra)


def test_a_download_can_name_one_artifact(tmp_path: Path) -> None:
    host = FakeHost(run_download=(0, ""))
    make(host, tmp_path).download(DONE, tmp_path / "out", name="FXMacroscope")
    assert ["gh", "run", "download", "7", "--name", "FXMacroscope", "--dir", str(tmp_path / "out"), "--repo", "fjcp-au/fx-scopekit"] in host.calls


def test_a_run_downloads_into_the_folder(tmp_path: Path) -> None:
    host = FakeHost(run_download=(0, ""))
    make(host, tmp_path).download(DONE, tmp_path / "out")
    assert ["gh", "run", "download", "7", "--dir", str(tmp_path / "out"), "--repo", "fjcp-au/fx-scopekit"] in host.calls


@pytest.mark.parametrize("name", ["swift-test", "swift-build"])
def test_the_front_matter_lists_no_runner(name: str) -> None:
    assert "name:        runner" not in (SCRIPTS / f"{name}.py").read_text(encoding="utf-8")


OWN = {**BUSY, "headBranch": "feat/x", "createdAt": "2026-12-30T03:00:00Z"}


def test_a_sent_back_item_cancels_its_waiting_run_and_exits_3(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(run_list=[[OWN]], run_view=OWN, run_cancel=(0, ""))
    run  = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, sent_back=lambda since: True)
    assert run.execute() == _github.SENT_BACK_EXIT == 3
    assert ["gh", "run", "cancel", "7", "--repo", "fjcp-au/fx-scopekit"] in host.calls
    assert "item was sent back: run cancelled, nothing to rerun" in capsys.readouterr().out


def test_a_run_is_left_alone_while_its_item_is_not_sent_back(tmp_path: Path) -> None:
    host = FakeHost(run_list=[[OWN]], run_view=[OWN, DONE], run_cancel=(0, ""))
    run  = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, sent_back=lambda since: False)
    assert run.execute() == 0
    assert not host.ran("run", "cancel")


def test_a_run_on_another_branch_is_left_running(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(run_list=[[BUSY]], run_view=BUSY, run_cancel=(0, ""))
    run  = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, sent_back=lambda since: True)
    assert run.execute() == 3
    assert not host.ran("run", "cancel")
    assert "left running" in capsys.readouterr().out


def test_the_runs_start_time_is_what_sent_back_is_asked_with(tmp_path: Path) -> None:
    asked = []
    host  = FakeHost(run_list=[[OWN]], run_view=OWN, run_cancel=(0, ""))
    _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, sent_back=lambda since: asked.append(since) or True).execute()
    assert asked == ["2026-12-30T03:00:00Z"]


def test_a_cancel_that_fails_is_said_and_the_exit_is_still_3(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    host = FakeHost(run_list=[[OWN]], run_view=OWN, run_cancel=(1, "no network"))
    run  = _github.GitHubRun(root=tmp_path, command=host, sleep=lambda seconds: None, sent_back=lambda since: True)
    assert run.execute() == 3
    assert "could not be cancelled" in capsys.readouterr().out
