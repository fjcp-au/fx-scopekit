"""
Keeps every script test off the real build queue: a stub that always says go stands in unless a test sets MICA_BUILD_QUEUE.
Also clears MICA_CWD and MICA_AGENT, so a run under MICA never picks the tests' checkout from the agent's own (173639).
"""

from __future__ import annotations

import sys
from pathlib import Path

import pytest


@pytest.fixture(autouse=True)
def no_real_build_queue(tmp_path_factory: pytest.TempPathFactory, monkeypatch: pytest.MonkeyPatch) -> None:
    stub = tmp_path_factory.getbasetemp() / "always-go-build-queue"
    stub.write_text(f"#!{sys.executable}\nprint('go')\n", encoding="utf-8")
    stub.chmod(0o755)
    monkeypatch.setenv("MICA_BUILD_QUEUE", str(stub))


@pytest.fixture(autouse=True)
def no_caller_checkout(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MICA_CWD", raising=False)
    monkeypatch.delenv("MICA_AGENT", raising=False)
