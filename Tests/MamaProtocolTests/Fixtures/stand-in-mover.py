"""
A stand-in for `fx-macromail run`: speaks protocol 1 on stdio, for MacromailSession's tests.
Standard library only, and no syntax newer than macOS's own python3 (3.9) reads.
"""

import json
import os
import sys


def emit(message: dict) -> None:
    print(json.dumps(message), flush=True)


def report(restarts: int) -> None:
    emit({"type": "microboxes", "microboxes": [
        {"path": "/tmp/a", "address": "a", "state": "ok", "waiting": restarts, "held": 0,
         "inbox": 0, "inbox_messages": []},
    ]})


def main() -> int:
    print("a diagnostic", file=sys.stderr, flush=True)
    code = os.environ.get("MOVER_STANDIN_EXIT")
    if code:
        print("settings missing: run fx-macromail init", file=sys.stderr, flush=True)
        return int(code)
    emit({"type": "hello", "version": "0.0.0-stand-in", "protocol": 1, "interval_seconds": 1.0})
    restarts = 0
    report(restarts)
    for line in sys.stdin:
        kind = json.loads(line).get("type")
        if kind == "restart":
            restarts += 1
            report(restarts)
        elif kind == "collect-deliver":
            emit({"type": "delivered", "id": "m.md", "from": "a", "to": "b",
                  "from_path": "/tmp/a/.microbox/archive/m.md",
                  "to_path": "/tmp/b/.microbox/inbox/m.md",
                  "at": "2026-11-03T09:00:00+11:00"})
        else:
            emit({"type": "error", "message": "unknown message type '%s'" % kind})
    emit({"type": "bye"})
    return 0


if __name__ == "__main__":
    sys.exit(main())
