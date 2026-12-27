#!/bin/zsh
# A stand-in fx-macroharness for the client's tests: speaks protocol 1 on stdin and
# stdout, just enough of it. One agent session, s1, at `ms`. Its answers:
#   ping -> pong; list -> sessions; start -> started (pid 4242), session-started (summary
#   running), then MICA's hello and prompt as events, then session-updated (idle, as
#   fx-macroharness 0.7.1 says it, titled "tabs"); attach -> attached; detach -> detached,
#   session-ending and session-ended (last-watcher-left); stop -> stopped, session-ending and session-ended
#   (stopped)
#   input whose text is "refuse-me" -> an error (the gate was already answered)
#   input whose text is "exit-now" -> a line on stderr, then exit 3
#   any other input -> gate-resolved, then the submission back as an entry event
#   a line that is no request -> an error
# A terminal session, t1 (fx-macroharness 0.5.0): start with kind terminal -> started
#   (pid 4343), session-started, a size in control (24x80) and a prompt as output;
#   attach t1 -> attached, a size not in control (40x120) and a redraw (ESC c, then the
#   prompt); take-control -> a size in control (30x100); resize -> a size in control at
#   the size asked; input with data -> that data back as output
# Sharing (fx-macroharness 0.6.0): share with a port -> shared at that port; share with
#   none -> shared at 50123; share with port 1 -> an error (the port is in use);
#   unshare -> unshared
# Summaries and microspaces (fx-macroharness 0.7.0): hello gives this client id 1; list
#   gives s1's summary (with 0.8.0's mail and 0.8.1's queue); microspaces -> the root
#   and ms
# The queue (fx-macroharness 0.9.0): queue -> queued (id q2), then session-updated with
#   the entry (a watcher's, client 1); unqueue of q1 (mail's) -> an error; any other
#   unqueue -> unqueued
# End of input stops it, as the real harness does: session-ending and session-ended
# (shutdown), exit 0.
# The protocol version comes from $FAKE_PROTOCOL (default 1).

print -r -- "{\"type\":\"hello\",\"protocol\":${FAKE_PROTOCOL:-1},\"version\":\"0.9.0\",\"kinds\":[\"agent\",\"mover\",\"terminal\"],\"root\":\"/tmp/macrospace\",\"client\":1}"
started=0
while IFS= read -r line; do
  req=${line#*\"req\":\"}
  req=${req%%\"*}
  case $line in
    *'"type":"ping"'*) print -r -- "{\"type\":\"pong\",\"req\":\"$req\"}" ;;
    *'"port":1,'*'"type":"share"'*)
      print -r -- "{\"type\":\"error\",\"req\":\"$req\",\"message\":\"port 1 is in use\"}" ;;
    *'"port":'*'"type":"share"'*)
      port=${line#*\"port\":}
      port=${port%%[,\}]*}
      print -r -- "{\"type\":\"shared\",\"req\":\"$req\",\"port\":$port}" ;;
    *'"type":"share"'*) print -r -- "{\"type\":\"shared\",\"req\":\"$req\",\"port\":50123}" ;;
    *'"type":"unshare"'*) print -r -- "{\"type\":\"unshared\",\"req\":\"$req\"}" ;;
    *'"type":"microspaces"'*)
      print -r -- "{\"type\":\"microspaces\",\"req\":\"$req\",\"items\":[{\"location\":\".\",\"name\":\"macrospace\"},{\"location\":\"ms\",\"name\":\"ms\"}]}" ;;
    *'"type":"queue"'*)
      text=${line#*\"text\":\"}
      text=${text%%\"*}
      print -r -- "{\"type\":\"queued\",\"req\":\"$req\",\"session\":\"s1\",\"id\":\"q2\"}"
      print -r -- "{\"type\":\"session-updated\",\"session\":\"s1\",\"summary\":{\"state\":\"working\",\"activity\":\"working\",\"queued\":[{\"id\":\"q2\",\"source\":\"watcher\",\"client\":1,\"text\":\"$text\"}]}}" ;;
    *'"id":"q1"'*'"type":"unqueue"'*)
      print -r -- "{\"type\":\"error\",\"req\":\"$req\",\"session\":\"s1\",\"message\":\"q1 is mail's, and can't be taken back\"}" ;;
    *'"type":"unqueue"'*)
      id=${line#*\"id\":\"}
      id=${id%%\"*}
      print -r -- "{\"type\":\"unqueued\",\"req\":\"$req\",\"session\":\"s1\",\"id\":\"$id\"}" ;;
    *'"type":"list"'*)
      if (( started )); then
        print -r -- "{\"type\":\"sessions\",\"req\":\"$req\",\"sessions\":[{\"session\":\"s1\",\"kind\":\"agent\",\"location\":\"ms\",\"watchers\":1,\"pid\":4242,\"summary\":{\"state\":\"idle\",\"activity\":\"idle\",\"title\":\"tabs\",\"mail\":1,\"queued\":[{\"id\":\"q1\",\"source\":\"mail\",\"text\":\"check your macromail\"}]}}]}"
      else
        print -r -- "{\"type\":\"sessions\",\"req\":\"$req\",\"sessions\":[]}"
      fi ;;
    *'"kind":"terminal"'*'"type":"start"'*)
      print -r -- "{\"type\":\"started\",\"req\":\"$req\",\"session\":\"t1\",\"kind\":\"terminal\",\"location\":\"ms\",\"pid\":4343}"
      print -r -- '{"type":"session-started","session":"t1","kind":"terminal","location":"ms"}'
      print -r -- '{"type":"event","session":"t1","payload":{"type":"size","rows":24,"cols":80,"control":true}}'
      print -r -- '{"type":"event","session":"t1","payload":{"type":"output","data":"JCA="}}' ;;
    *'"session":"t1"'*'"type":"attach"'*)
      print -r -- "{\"type\":\"attached\",\"req\":\"$req\",\"session\":\"t1\",\"kind\":\"terminal\",\"location\":\"ms\"}"
      print -r -- '{"type":"event","session":"t1","payload":{"type":"size","rows":40,"cols":120,"control":false}}'
      print -r -- '{"type":"event","session":"t1","payload":{"type":"output","data":"G2MkIA=="}}' ;;
    *'"type":"take-control"'*'"session":"t1"'*)
      print -r -- '{"type":"event","session":"t1","payload":{"type":"size","rows":30,"cols":100,"control":true}}' ;;
    *'"type":"resize"'*'"session":"t1"'*)
      rows=${line#*\"rows\":}
      rows=${rows%%[,\}]*}
      cols=${line#*\"cols\":}
      cols=${cols%%[,\}]*}
      print -r -- "{\"type\":\"event\",\"session\":\"t1\",\"payload\":{\"type\":\"size\",\"rows\":$rows,\"cols\":$cols,\"control\":true}}" ;;
    *'"data":"'*'"session":"t1"'*)
      data=${line#*\"data\":\"}
      data=${data%%\"*}
      print -r -- "{\"type\":\"event\",\"session\":\"t1\",\"payload\":{\"type\":\"output\",\"data\":\"$data\"}}" ;;
    *'"type":"start"'*)
      started=1
      print -r -- "{\"type\":\"started\",\"req\":\"$req\",\"session\":\"s1\",\"kind\":\"agent\",\"location\":\"ms\",\"pid\":4242}"
      print -r -- '{"type":"session-started","session":"s1","kind":"agent","location":"ms","summary":{"state":"running"}}'
      print -r -- '{"type":"event","session":"s1","payload":{"type":"hello","protocol":2,"version":"1.70.0","features":["replay-requests","live-entries"]}}'
      print -r -- '{"type":"event","session":"s1","payload":{"type":"prompt","percent":3,"marker":"","time":"t","provider":"p","conversation":"t"}}'
      print -r -- '{"type":"session-updated","session":"s1","summary":{"state":"idle","activity":"idle","title":"tabs"}}' ;;
    *'"type":"attach"'*) print -r -- "{\"type\":\"attached\",\"req\":\"$req\",\"session\":\"s1\",\"kind\":\"agent\",\"location\":\"ms\"}" ;;
    *'"type":"detach"'*)
      print -r -- "{\"type\":\"detached\",\"req\":\"$req\",\"session\":\"s1\"}"
      print -r -- '{"type":"session-ending","session":"s1","reason":"last-watcher-left"}'
      print -r -- '{"type":"session-ended","session":"s1","reason":"last-watcher-left"}' ;;
    *'"type":"stop"'*)
      print -r -- "{\"type\":\"stopped\",\"req\":\"$req\",\"session\":\"s1\"}"
      print -r -- '{"type":"session-ending","session":"s1","reason":"stopped"}'
      print -r -- '{"type":"session-ended","session":"s1","reason":"stopped"}' ;;
    *'"text":"refuse-me"'*)
      print -r -- "{\"type\":\"error\",\"req\":\"$req\",\"session\":\"s1\",\"message\":\"the \`prompt\` gate was already answered\"}" ;;
    *'"text":"exit-now"'*)
      print -u2 -r -- "fake-harness: exiting as asked"
      exit 3 ;;
    *'"type":"input"'*)
      text=${line#*\"text\":\"}
      text=${text%%\"*}
      print -r -- '{"type":"gate-resolved","session":"s1","gate":"prompt"}'
      print -r -- "{\"type\":\"event\",\"session\":\"s1\",\"payload\":{\"type\":\"entry\",\"entry\":{\"kind\":\"user\",\"seq\":1,\"at\":\"t\",\"text\":\"$text\"}}}" ;;
    *) print -r -- "{\"type\":\"error\",\"req\":\"$req\",\"message\":\"not a request\"}" ;;
  esac
done
if (( started )); then
  print -r -- '{"type":"session-ending","session":"s1","reason":"shutdown"}'
  print -r -- '{"type":"session-ended","session":"s1","reason":"shutdown"}'
fi
exit 0
