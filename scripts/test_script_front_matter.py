"""
Checks the front matter of every curated script: an unquoted value with ": " in it is invalid YAML and makes MICA drop the script's tool.
Run: uv run pytest scripts
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest

MICROSPACE = Path(__file__).resolve().parents[1] / ".microspace"
SCRIPTS    = sorted(MICROSPACE.glob("*-scripts/*.py"))
MARKER     = "# ---"
FIELD      = re.compile(r"^\s*(?:- )?[\w-]+:\s+(?P<value>\S.*)$")
QUOTED     = ("\"", "'", "|", ">", "[", "{")


def to_unquoted_values(text: str) -> list[str]:
    lines = text.splitlines()
    if MARKER not in lines:
        return []

    start = lines.index(MARKER) + 1
    end   = lines.index(MARKER, start)
    body  = [line.removeprefix("# ").removeprefix("#") for line in lines[start:end]]
    found = [FIELD.match(line) for line in body]
    return [each["value"] for each in found if each and not each["value"].startswith(QUOTED)]


def test_there_are_scripts_to_check() -> None:
    assert SCRIPTS


@pytest.mark.parametrize("script", SCRIPTS, ids=lambda path: f"{path.parent.name}/{path.name}")
def test_no_unquoted_front_matter_value_holds_a_colon_and_space(script: Path) -> None:
    bad = [value for value in to_unquoted_values(script.read_text(encoding="utf-8")) if ": " in value]
    assert not bad, f"{script.name}: quote or reword {bad[0][:60]!r}"


def test_the_check_fails_on_the_text_that_broke_the_tools() -> None:
    text = "\n".join([MARKER, "# args:", "#   - name: item", "#     description: with local true only (required then): the id", MARKER])
    assert [value for value in to_unquoted_values(text) if ": " in value] == ["with local true only (required then): the id"]


def test_a_quoted_value_and_a_script_without_front_matter_pass() -> None:
    assert to_unquoted_values("\n".join([MARKER, "# description: \"a: b\"", MARKER])) == []
    assert to_unquoted_values("print('x')\n") == []
