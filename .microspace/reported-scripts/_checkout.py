"""
Picks the checkout a swift script builds: the caller's own worktree, never main by mistake (173639).
"""

from __future__ import annotations

import os
import re
from dataclasses import dataclass
from pathlib     import Path
from typing      import Self

type AgentName = str

WORKTREES: str            = "worktrees"
# MICA_AGENT is the start stamp, then the agent's name: 2026-12-13-014311+0800-bli-173639-engineer
STAMP:     re.Pattern[str] = re.compile(r"^\d{4}-\d{2}-\d{2}-\d{6}[+-]\d{4}-")


class CheckoutError(Exception): ...


@dataclass(frozen=True)
class CheckoutRule:
    """
    In order: the `root` argument; MICA_CWD inside worktrees/<name>/ is that worktree; MICA_CWD at worktrees/
    is worktrees/<the agent's bare name>/, else refused; MICA_CWD at the root or under main is main.
    The result must be the microspace's own checkout or a folder directly under its worktrees/.
    """
    microspace: Path
    cwd:        Path | None
    agent:      AgentName | None
    override:   Path | None = None

    @classmethod
    def from_environment(cls, microspace: Path, override: str | None = None) -> Self:
        cwd = os.environ.get("MICA_CWD")
        return cls(microspace=microspace.resolve(),
                   cwd=Path(cwd).resolve() if cwd else None,
                   agent=os.environ.get("MICA_AGENT") or None,
                   override=Path(override).expanduser().resolve() if override else None)

    @property
    def worktrees(self) -> Path:
        return self.microspace / WORKTREES

    def to_root(self) -> Path:
        # resolved before the guard, so a name like .. cannot slip main in as a worktree
        root = (self.override or self.from_caller()).resolve()
        if root != self.microspace and root.parent != self.worktrees:
            raise CheckoutError(f"{root} is neither this microspace's checkout nor a folder directly under {self.worktrees}")
        if not root.is_dir():
            raise CheckoutError(f"no checkout at {root}")
        return root

    def from_caller(self) -> Path:
        if self.cwd is None:
            return self.microspace
        if self.cwd == self.worktrees:
            return self.worktrees / self.to_bare_name()
        if self.cwd.is_relative_to(self.worktrees):
            return self.worktrees / self.cwd.relative_to(self.worktrees).parts[0]
        if self.cwd.is_relative_to(self.microspace):
            return self.microspace
        raise CheckoutError(f"the working directory {self.cwd} is outside this microspace {self.microspace}")

    def to_bare_name(self) -> AgentName:
        if not self.agent or not (name := STAMP.sub("", self.agent)):
            raise CheckoutError(f"started in {self.worktrees} with no agent name (MICA_AGENT), so no worktree to pick: pass root")
        if name in (".", "..") or "/" in name or not (self.worktrees / name).is_dir():
            raise CheckoutError(f"started in {self.worktrees}, but there is no worktree {self.worktrees / name} for agent {name}: "
                                "pass root, or ask for a worktree (never tested on main by mistake)")
        return name
