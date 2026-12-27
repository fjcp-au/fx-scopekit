# ---
# description: "by default tests on GitHub: finds or starts the ci.yml run for the pushed commit (the whole build and suite), waits, and prints the end of a failure's log; refuses uncommitted or unpushed work, naming it, and a filter or skip-build (they need local true); exit 5 means the run is still going, so run the tool again to keep waiting. with local true: run fx-scopekit's `swift test` on the host (a reported script: every run is in the audit trail, so it can reach the build queue), with --disable-sandbox and its caches under $TMPDIR. builds first unless skip-build. first claims a light build slot (size 1) from the build queue for `item` (and frees it at the end, on a failure and on a signal); when the claim is waiting it stops at once with the queue's words and tests nothing (exit 3): end your turn, mail wakes you; when the queue itself fails it stops with exit 4: do not wait for mail. a claim you already hold by hand is used and left held. returns the exit code, every failing-test and compile-error line, then the tail of the output (the whole output is in tmp/swift-test.log). a dependency change (swift package resolve or update) is not this tool's: it needs the host."
#
# args:
#   - name:        filter
#     description: optional `swift test --filter` pattern (a test or suite name, regex); omit to run every test
#
#   - name:        item
#     description: with local true only (required then), the backlog item id (6 digits) the run is for; several as ids joined by commas, no spaces (e.g. 091124,051737); or none (always deliberate)
#
#   - name:        priority
#     description: the item's priority, for the build queue (immediate, top, high, medium, low or none; default medium)
#
#   - name:        root
#     description: optional path of the checkout to test (the main checkout or a folder directly under worktrees/); omit to test the caller's own (the worktree its working directory is in, or worktrees/<its name>/ when it works from worktrees/, else main). the first line of the output names the checkout.
#
#   - name:        skip-build
#     description: test the already built products (--skip-build); build first with swift-build
#     arg-type:    boolean
#
#   - name:        local
#     description: true to test on this Mac, in a build-queue slot, as before (default false, which means GitHub)
#     arg-type:    boolean
#
#   - name:        runner
#     description: for a workflow step that wants it (ci.yml runs swift directly), test here with no slot; refused unless GITHUB_ACTIONS is true
#     arg-type:    boolean
#
# when:        you need to run this repo's Swift tests, all or filtered
# timeout:     3000
# stdout:      the queue's words first (exit 3 means waiting, nothing tested; exit 4 means the queue failed, nothing tested), then the command, exit code, failure lines, and the tail of the output. on GitHub, the checkout, commit and run lines, then exit 0 for a passed run, 1 for a failed run with the tail of its failed-step log, 2 for a refusal (uncommitted or unpushed work, a filter or skip-build, gh failing), 5 for a run still going or cancelled (run the tool again)
# ---

"""
Run fx-scopekit's swift tests on the host.
"""

from __future__ import annotations

import argparse
import sys

import _checkout
import _swift


def main() -> int:
    parser = argparse.ArgumentParser(description="run fx-scopekit's swift tests on the host")
    parser.add_argument("--filter",     default=None)
    parser.add_argument("--item",       default=None)
    parser.add_argument("--local",      default="false", choices=["true", "false"])
    parser.add_argument("--runner",     default="false", choices=["true", "false"])
    parser.add_argument("--priority",   default="medium")
    parser.add_argument("--root",       default=None)
    parser.add_argument("--skip-build", default="false", choices=["true", "false"])
    args   = parser.parse_args()
    extra  = (*(["--skip-build"] if args.skip_build == "true" else []),
              *(["--filter", args.filter] if args.filter else []))
    local_only = [name for name, given in (("filter", args.filter), ("skip-build", args.skip_build == "true")) if given]
    try:
        mode = _swift.Mode.from_flags(args.local == "true", args.runner == "true")
        run  = _swift.SwiftRun.from_environment("test", extra, args.item or "none", args.priority, args.root)
    except _checkout.CheckoutError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    if refusal := mode.to_refusal(args.item, local_only):
        print(f"refused: {refusal}")
        return 2
    return run.go(mode)


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
