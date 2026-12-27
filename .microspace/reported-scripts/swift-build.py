# ---
# description: "run fx-scopekit's `swift build --build-tests` on the host (a reported script: every run is in the audit trail, so it can reach the build queue), with --disable-sandbox and its caches under $TMPDIR. first claims a heavy build slot from the build queue for `item` (and frees it at the end, on a failure and on a signal); when the claim is waiting it stops at once with the queue's words and builds nothing (exit 3): end your turn, mail wakes you; when the queue itself fails it stops with exit 4: do not wait for mail. a claim you already hold by hand is used and left held. returns the exit code, every compile-error line, then the tail of the output (the whole output is in tmp/swift-build.log). a dependency change (swift package resolve or update) is not this tool's: it needs the host."
#
# args:
#   - name:        item
#     description: the backlog item id (6 digits) the build is for; several as ids joined by commas, no spaces (e.g. 091124,051737); or none (always deliberate)
#     required:    true
#
#   - name:        priority
#     description: the item's priority, for the build queue (immediate, top, high, medium, low or none; default medium)
#
#   - name:        root
#     description: optional path of the checkout to build (the main checkout or a folder directly under worktrees/); omit to build the caller's own (the worktree its working directory is in, or worktrees/<its name>/ when it works from worktrees/, else main). the first line of the output names the checkout.
#
# when:        you need to build this repo's Swift targets and tests
# timeout:     1200
# stdout:      the queue's words first (exit 3 means waiting, nothing built; exit 4 means the queue failed, nothing built), then the command, exit code, error lines, and the tail of the output
# ---

"""
Build fx-scopekit's swift targets and tests on the host, inside the build queue.
"""

from __future__ import annotations

import argparse
import sys

import _checkout
import _swift


def main() -> int:
    parser = argparse.ArgumentParser(description="build fx-scopekit's swift targets and tests on the host")
    parser.add_argument("--item",     required=True)
    parser.add_argument("--priority", default="medium")
    parser.add_argument("--root",     default=None)
    args   = parser.parse_args()
    try:
        run = _swift.SwiftRun.from_environment("build", ("--build-tests",), args.item, args.priority, args.root)
    except _checkout.CheckoutError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    return run.execute()


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
