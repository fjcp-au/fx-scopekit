# ---
# description: "by default builds on GitHub: finds or starts the ci.yml run for the pushed commit (it builds and tests together, so the same run answers swift-test), waits, and prints the end of a failure's log; refuses uncommitted or unpushed work, naming it; exit 5 means the run is still going, so run the tool again to keep waiting. with local true: run fx-scopekit's `swift build --build-tests` on the host (a reported script: every run is in the audit trail, so it can reach the build queue), with --disable-sandbox and its caches under $TMPDIR. first claims a heavy build slot from the build queue for `item` (and frees it at the end, on a failure and on a signal); when the claim is waiting it stops at once with the queue's words and builds nothing (exit 3): end your turn, mail wakes you; when the queue itself fails it stops with exit 4: do not wait for mail. a claim you already hold by hand is used and left held. returns the exit code, every compile-error line, then the tail of the output (the whole output is in tmp/swift-build.log). a dependency change (swift package resolve or update) is not this tool's: it needs the host."
#
# args:
#   - name:        item
#     description: with local true only (required then), the backlog item id (6 digits) the build is for; several as ids joined by commas, no spaces (e.g. 091124,051737); or none (always deliberate)
#
#   - name:        priority
#     description: the item's priority, for the build queue (immediate, top, high, medium, low or none; default medium)
#
#   - name:        root
#     description: optional path of the checkout to build (the main checkout or a folder directly under worktrees/); omit to build the caller's own (the worktree its working directory is in, or worktrees/<its name>/ when it works from worktrees/, else main). the first line of the output names the checkout.
#
#   - name:        local
#     description: true to build on this Mac, in a build-queue slot, as before (default false, which means GitHub)
#     arg-type:    boolean
#
#   - name:        runner
#     description: for a workflow step that wants it (ci.yml runs swift directly), build here with no slot; refused unless GITHUB_ACTIONS is true
#     arg-type:    boolean
#
# when:        you need to build this repo's Swift targets and tests
# timeout:     3000
# stdout:      the queue's words first (exit 3 means waiting, nothing built; exit 4 means the queue failed, nothing built), then the command, exit code, error lines, and the tail of the output. on GitHub, the checkout, commit and run lines, then exit 0 for a passed run, 1 for a failed run with the tail of its failed-step log, 2 for a refusal (uncommitted or unpushed work, gh failing), 5 for a run still going or cancelled (run the tool again)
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
    parser.add_argument("--item",     default=None)
    parser.add_argument("--local",    default="false", choices=["true", "false"])
    parser.add_argument("--runner",   default="false", choices=["true", "false"])
    parser.add_argument("--priority", default="medium")
    parser.add_argument("--root",     default=None)
    args   = parser.parse_args()
    try:
        mode = _swift.Mode.from_flags(args.local == "true", args.runner == "true")
        run  = _swift.SwiftRun.from_environment("build", ("--build-tests",), args.item or "none", args.priority, args.root)
    except _checkout.CheckoutError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    if refusal := mode.to_refusal(args.item, []):
        print(f"refused: {refusal}")
        return 2
    return run.go(mode)


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
