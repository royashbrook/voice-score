#!/usr/bin/env bash
# end-to-end check on fake transcripts: the corpus keeps only what a person typed and what the
# agent answered, drops everything a program wrote, then train + score + explain run on it.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" VOICE_SCORE_HOME="$tmp/vs"
fail() { echo "FAIL: $*"; exit 1; }

mkdir -p "$HOME/.claude/projects/p1/s1/subagents" "$HOME/.codex/sessions/2026/09/01" "$VOICE_SCORE_HOME"
you=(); agent=()
for i in $(seq 1 300); do
  you+=("ok so number $i. lets just ship it and see what breaks lol, i mean it's fine")
  agent+=("Certainly! I've completed task $i. Here is a comprehensive summary of the changes I made to the module.")
done
{
  for i in $(seq 0 299); do
    jq -cn --arg t "${you[$i]}" '{type:"user",message:{content:$t},timestamp:"2026-09-01T00:00:00Z"}'
    jq -cn --arg t "${agent[$i]}" '{type:"assistant",message:{content:[{type:"text",text:$t}]},timestamp:"2026-09-01T00:00:01Z"}'
  done
  jq -cn '{type:"user",message:{content:"<system-reminder>injected by the harness, not me</system-reminder>"}}'
  jq -cn '{type:"user",isSidechain:true,message:{content:"a prompt the parent agent wrote for a helper"}}'
  jq -cn '{type:"user",message:{content:"[bot] a notification some tool typed into my prompt"}}'
  jq -cn '{type:"user",message:{content:"here is a log i pasted\n```\nerror at line 3\n```"}}'
} > "$HOME/.claude/projects/p1/s1.jsonl"
jq -cn '{type:"user",message:{content:"subagent transcript prompt written by an agent"}}' > "$HOME/.claude/projects/p1/s1/subagents/a.jsonl"

codex() { # file source parent message
  { jq -cn --argjson src "$2" --arg par "$3" '{type:"session_meta",payload:({source:$src} + (if $par=="" then {} else {parent_thread_id:$par} end))}'
    jq -cn --arg m "$4" '{type:"event_msg",payload:{type:"user_message",message:$m}}'; } > "$HOME/.codex/sessions/2026/09/01/$1.jsonl"
}
codex root '"cli"' '' "hey can you look at the feed job, it broke again last night"
codex exec '"exec"' '' "automated prompt from a script run"
codex child '{"subagent":{"thread_spawn":{}}}' 'p1' "spawned worker instructions"

printf '^\\[bot\\]\n' > "$VOICE_SCORE_HOME/ignore"
node "$here/bin/voice-score" corpus 2>/dev/null
c="$VOICE_SCORE_HOME/corpus.jsonl"
[ "$(stat -f %Lp "$c" 2>/dev/null || stat -c %a "$c")" = 600 ] || fail "corpus is not private (600)"
jq -e 'select(.role=="you" and (.text|test("injected|parent agent|subagent|notification|automated|spawned|```")))' "$c" >/dev/null && fail "machine-written text got into your turns"
jq -e 'select(.role=="you" and .source=="codex" and (.text|test("feed job")))' "$c" >/dev/null || fail "the interactive codex turn is missing"
[ "$(jq -s '[.[]|select(.role=="you")]|length' "$c")" = 301 ] || fail "expected 301 of your turns"
[ "$(jq -s '[.[]|select(.role=="agent")]|length' "$c")" = 300 ] || fail "expected 300 agent turns"

node "$here/bin/voice-score" train --holdout 0.2 >/dev/null 2>&1
p=$(echo "so yeah it broke again lol, i mean whatever, lets just ship it and see" | node "$here/bin/voice-score" score | jq .p_you)
a=$(echo "Certainly! Here is a comprehensive summary of the changes I made to the authentication module." | node "$here/bin/voice-score" score | jq .p_you)
awk -v p="$p" -v a="$a" 'BEGIN{exit !(p > 0.5 && a < 0.5)}' || fail "scores wrong way round: you=$p agent=$a"
echo "Certainly! Here is a comprehensive summary." | node "$here/bin/voice-score" explain | jq -e '.toward_agent|length > 0' >/dev/null || fail "explain names no pushes"
[ "$(echo 'However, it works; ok — done.' | node "$here/bin/voice-mech")" = "But it works. Ok, done." ] || fail "voice-mech output changed"
echo "ok: corpus filters, train, score, explain, mech"
