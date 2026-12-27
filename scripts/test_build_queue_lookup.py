"""
Tests that build-queue is found on PATH, and that no moved file or old lookup comes back (design 094500, step 2).
Run: uv run pytest scripts
"""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

ROOT   = Path(__file__).resolve().parents[1]
STAGED = ROOT / ".microspace" / "reported-scripts"
sys.path.insert(0, str(STAGED))

import _buildqueue as _queue  # noqa: E402

OLD_LOOKUPS = ("MICA_USER_CONFIG", "safe-scripts", "build-queue.py")
MOVED_FILES = ("build-queue.py", "queues.py", "stage-move.py")


def test_the_claim_goes_to_the_build_queue_on_path(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    log  = tmp_path / "log"
    tool = tmp_path / "build-queue"
    tool.write_text(f"#!{sys.executable}\nimport sys\nfrom pathlib import Path\nPath({str(log)!r}).write_text(' '.join(sys.argv[1:]))\nprint('go')\n", encoding="utf-8")
    tool.chmod(0o755)
    monkeypatch.delenv("MICA_BUILD_QUEUE")
    monkeypatch.setenv("PATH", str(tmp_path))
    assert _queue.BuildQueue.from_environment("063612", "high").claim().outcome == _queue.GO
    assert log.read_text(encoding="utf-8").startswith("--command claim --item 063612")


def test_with_nothing_on_path_the_claim_fails(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MICA_BUILD_QUEUE")
    monkeypatch.setenv("PATH", str(tmp_path))
    claimed = _queue.BuildQueue.from_environment("063612", "high").claim()
    assert claimed.outcome == _queue.FAILED
    assert "no build-queue on PATH" in claimed.said


@pytest.mark.parametrize("word", OLD_LOOKUPS)
def test_no_script_looks_for_the_queue_in_the_user_config_again(word: str) -> None:
    assert not [each.name for each in STAGED.glob("*.py") if word in each.read_text(encoding="utf-8")]


def test_no_moved_file_comes_back() -> None:
    assert not [each for each in (ROOT / ".microspace").rglob("*") if each.name in MOVED_FILES]
