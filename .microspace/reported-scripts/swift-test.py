# ---
# description: "run fx-scopekit's `swift test` on the host (a reported script: every run is in the audit trail, so it can reach the build queue), with --disable-sandbox and its caches under $TMPDIR. builds first unless skip-build. first claims a light build slot (size 1) from the build queue for `item` (and frees it at the end, on a failure and on a signal); when the claim is waiting it stops at once with the queue's words and tests nothing (exit 3): end your turn, mail wakes you; when the queue itself fails it stops with exit 4: do not wait for mail. a claim you already hold by hand is used and left held. returns the exit code, every failing-test and compile-error line, then the tail of the output (the whole output is in tmp/swift-test.log). a dependency change (swift package resolve or update) is not this tool's: it needs the host."
#
# args:
#   - name:        filter
#     description: optional `swift test --filter` pattern (a test or suite name, regex); omit to run every test
#
#   - name:        item
#     description: the backlog item id (6 digits) the run is for; several as ids joined by commas, no spaces (e.g. 091124,051737); or none (always deliberate)
#     required:    true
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
# when:        you need to run this repo's Swift tests, all or filtered
# timeout:     1200
# stdout:      the queue's words first (exit 3 means waiting, nothing tested; exit 4 means the queue failed, nothing tested), then the command, exit code, failure lines, and the tail of the output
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
    parser.add_argument("--item",       required=True)
    parser.add_argument("--priority",   default="medium")
    parser.add_argument("--root",       default=None)
    parser.add_argument("--skip-build", default="false", choices=["true", "false"])
    args   = parser.parse_args()
    extra  = (*(["--skip-build"] if args.skip_build == "true" else []),
              *(["--filter", args.filter] if args.filter else []))
    try:
        run = _swift.SwiftRun.from_environment("test", extra, args.item, args.priority, args.root)
    except _checkout.CheckoutError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    return run.execute()


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
