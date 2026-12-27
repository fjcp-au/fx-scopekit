#!/usr/bin/env python3
"""A stand-in `fx-microharness` (the protocol core, no flags) for MACS's tests: speaks
MICA's JSONL protocol v2 (fx-microharness docs/protocol.md) from a script, and records
every line it receives (in $MICA_STANDIN_LOG, when set).

Like MICA 1.46: stdout carries protocol lines only, `hello` first; stderr is free text;
titles are only idle and working; an interrupt at the prompt, a quit or the end of input
ends the session with exit 0. Per submitted line:
  approve me -> an approval gate; its decision comes back as the answer
  ask me     -> a reply gate; the reply comes back as the answer
  $<cmd>     -> a shell gate. A `shell` reply (the client ran it, as MACS does since
                4 Nov) is acknowledged with a notice naming the command, its code
                and its output; the eof reply makes it run core-side (pretend, as
                MICA 1.57 does): shell-started, shell-output, shell-done. With
                $MICA_STANDIN_CWD set, the gate carries it as its `cwd`, and the notice
                adds the reply's `cwd` or `cwd_outside` when it has one.
  wait       -> a turn that waits on stdin: an interrupt cuts it short; end of input
                ends the session at once, mid-turn
  deaf       -> stops reading stdin for a minute (for end()'s backstop)
  exit <n>   -> exits with code n
  anything   -> a working turn: a tool call, a log line, an answer echoing the text
"""
import json, os, select, sys, time

log = open(os.environ["MICA_STANDIN_LOG"], "a") if os.environ.get("MICA_STANDIN_LOG") else None


def send(**message):
    print(json.dumps(message), flush=True)


def receive():
    """The next inbound line as a dict; None at end of input. The bare word `interrupt`
    reads as {"type": "interrupt"}."""
    line = sys.stdin.readline()
    if not line:
        return None
    line = line.rstrip("\n")
    if log:
        log.write(line + "\n")
        log.flush()
    return {"type": "interrupt"} if line == "interrupt" else json.loads(line)


def gate(**request):
    send(**request)
    reply = receive()
    if reply is None:
        sys.exit(0)  # end of input ends the session, whatever the gate
    return reply


def prompt():
    send(type="title", activity="idle")
    return gate(type="prompt", percent=7, marker="", time="c-1", provider="stand-in",
                conversation="c-1")


send(type="hello", protocol=2, version="0.0.0-stand-in")
print("a diagnostic", file=sys.stderr, flush=True)
send(type="provider-changed", name="stand-in")
send(type="conversation-changed", id="c-1")
send(type="history-done", omitted=0)  # a fresh conversation: no history, but always sent
while True:
    reply = prompt()
    if reply["type"] in ("quit", "interrupted", "interrupt"):
        sys.exit(0)
    text = reply.get("text", "")
    send(type="title", activity="working")
    if text == "approve me":
        decision = gate(type="approve", command="git push", detail="all of it")
        send(type="answer", text="decision: " + decision.get("answer", decision["type"]))
    elif text == "ask me":
        answer = gate(type="reply", request="Which branch?")
        send(type="answer", text="got: " + answer.get("text", answer["type"]))
    elif text.startswith("$"):
        shared = text.startswith("$$")
        command = text[2:] if shared else text[1:]
        where = {"cwd": os.environ.get("MICA_STANDIN_CWD", ".")}
        reply = gate(type="shell", command=command, shared=shared, **where)
        if reply["type"] == "shell":
            finished = "".join(", %s %s" % (key, reply[key]) for key in ("cwd", "cwd_outside") if key in reply)
            send(type="notice", text="[client ran: %s, code %d, output %r%s]"
                 % (reply["command"], reply["code"], reply["output"], finished),
                 voice="plain", blank_after=True)
        elif reply["type"] != "eof":
            send(type="notice", text="[no eof: nothing ran]", voice="plain", blank_after=True)
        else:
            send(type="shell-started", command=command, shared=shared)
            send(type="shell-output", text="\x1b[1mran\x1b[0m: " + command + "\n")
            send(type="shell-done", command=command, code=0)
        if shared:
            send(type="notice", text="[added to the conversation]", voice="harness",
                 blank_after=False, separate=True)
    elif text == "wait":
        ready, _, _ = select.select([sys.stdin], [], [], 60)
        if ready:
            interrupt = receive()
            if interrupt is None:
                sys.exit(0)
            send(type="notice", text="[interrupted]", voice="plain", blank_after=True)
    elif text == "deaf":
        time.sleep(60)
    elif text.startswith("exit "):
        sys.exit(int(text.split()[1]))
    else:
        send(type="tool-banner", name="READ FILE", args="README.md", attention="plain")
        send(type="activity-event", text="reads README.md")
        send(type="blank-line")
        send(type="answer", text="you said: " + text)
        send(type="activity-event", text="AI: you said: " + text)
