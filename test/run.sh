#!/usr/bin/env bash
# end-to-end check on fake transcripts: the corpus keeps only what a person typed and what the
# agent answered, drops everything a program wrote, then train + score + explain run on it.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" VOICE_SCORE_HOME="$tmp/vs"
fail() { echo "FAIL: $*"; exit 1; }
command -v jq >/dev/null || fail "the tests need jq on the path"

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
  jq -cn '{type:"user",isMeta:true,message:{content:"a slash command expanded by the harness"}}'
  jq -cn '{type:"user",entrypoint:"sdk-cli",message:{content:"a headless claude -p rewrite prompt"}}'
  jq -cn '{type:"user",turnOrigin:"scheduled",message:{content:"a scheduled task fired this prompt"}}'
} > "$HOME/.claude/projects/p1/s1.jsonl"
jq -cn '{type:"user",message:{content:"subagent transcript prompt written by an agent"}}' > "$HOME/.claude/projects/p1/s1/subagents/a.jsonl"
# a 2-byte character straddling the reader's 1 MiB chunk boundary must come through whole
node -e 'const pre = "{\"type\":\"user\",\"message\":{\"content\":\"straddle ";
  const pad = (1 << 20) - 1 - Buffer.byteLength(pre) - 1;
  process.stdout.write(" ".repeat(pad) + "\n" + pre + "é marks the spot for the chunk test\"}}\n")' > "$HOME/.claude/projects/p1/utf.jsonl"

codex() { # file source parent message
  { jq -cn --argjson src "$2" --arg par "$3" '{type:"session_meta",payload:({source:$src} + (if $par=="" then {} else {parent_thread_id:$par} end))}'
    jq -cn --arg m "$4" '{type:"event_msg",payload:{type:"user_message",message:$m}}'; } > "$HOME/.codex/sessions/2026/09/01/$1.jsonl"
}
codex root '"cli"' '' "hey can you look at the feed job, it broke again last night"
# most rollouts only have the response_item form, next to context codex injects into the user role
{ jq -cn '{type:"session_meta",payload:{source:"vscode"}}'
  jq -cn '{type:"response_item",payload:{type:"message",role:"user",content:[{type:"input_text",text:"<environment_context>cwd and shell, injected</environment_context>"}]}}'
  jq -cn '{type:"response_item",payload:{type:"message",role:"user",content:[{type:"input_text",text:"can we rename the thing to something shorter? café 😀 naïve"}]}}'
} > "$HOME/.codex/sessions/2026/09/01/items.jsonl"
codex attach '"cli"' '' "$(printf '\n# Files mentioned by the user:\n\n## notes.md: /tmp/notes.md\n\n## My request for Codex:\nwhy does this file keep growing, is it the job')"
codex attach2 '"cli"' '' "$(printf '# Files mentioned by the user:\n\n## other.md: /tmp/other.md injected list only')"
codex exec '"exec"' '' "automated prompt from a script run"
codex child '{"subagent":{"thread_spawn":{}}}' 'p1' "spawned worker instructions"

printf '^\\[bot\\]\n' > "$VOICE_SCORE_HOME/ignore"
node "$here/bin/voice-score" corpus 2>/dev/null
c="$VOICE_SCORE_HOME/corpus.jsonl"
[ "$(stat -c %a "$c" 2>/dev/null || stat -f %Lp "$c")" = 600 ] || fail "corpus is not private (600)"
jq -e 'select(.role=="you" and (.text|test("injected|parent agent|subagent|notification|automated|spawned|expanded|headless|scheduled|```")))' "$c" >/dev/null && fail "machine-written text got into your turns"
jq -e 'select(.role=="you" and .text=="can we rename the thing to something shorter? café 😀 naïve")' "$c" >/dev/null || fail "the response_item codex turn is missing or mangled"
jq -e 'select(.role=="you" and .text=="straddle é marks the spot for the chunk test")' "$c" >/dev/null || fail "a character split across read chunks got mangled"
jq -e 'select(.role=="you" and .source=="codex" and (.text|test("feed job")))' "$c" >/dev/null || fail "the interactive codex turn is missing"
jq -e 'select(.role=="you" and .text=="why does this file keep growing, is it the job")' "$c" >/dev/null || fail "an attached-file codex turn kept its file list or lost the request"
[ "$(jq -s '[.[]|select(.role=="you")]|length' "$c")" = 304 ] || fail "expected 304 of your turns"
[ "$(jq -s '[.[]|select(.role=="agent")]|length' "$c")" = 300 ] || fail "expected 300 agent turns"

head -20 "$c" > "$tmp/tiny.jsonl"
node "$here/bin/voice-score" train "$tmp/tiny.jsonl" --out "$tmp/tiny-model.json" >/dev/null 2>&1 && fail "trained a model on 20 rows"
[ -e "$tmp/tiny-model.json" ] && fail "a refused train still wrote a model"
node "$here/bin/voice-score" train --holdout 0.2 >/dev/null 2>&1
p=$(echo "so yeah it broke again lol, i mean whatever, lets just ship it and see" | node "$here/bin/voice-score" score | jq .p_you)
a=$(echo "Certainly! Here is a comprehensive summary of the changes I made to the authentication module." | node "$here/bin/voice-score" score | jq .p_you)
awk -v p="$p" -v a="$a" 'BEGIN{exit !(p > 0.5 && a < 0.5)}' || fail "scores wrong way round: you=$p agent=$a"
echo "Certainly! Here is a comprehensive summary." | node "$here/bin/voice-score" explain | jq -e '.toward_agent|length > 0' >/dev/null || fail "explain names no pushes"
[ "$(echo 'However, it works; ok — done.' | node "$here/bin/voice-mech")" = "But it works. Ok, done." ] || fail "voice-mech output changed"
[ "$(printf 'use `a; b` for 2019–2021\nship it and let me know if it breaks' | node "$here/bin/voice-mech")" = "$(printf 'use `a; b` for 2019–2021\nship it and let me know if it breaks')" ] || fail "voice-mech touched code, a range, or a mid-line phrase"

# voice-mech: code passes through byte for byte, and prose edits stay inside their patterns
mech() { printf "$1" | node "$here/bin/voice-mech"; }
same() { [ "$(mech "$1")" = "$(printf "$1")" ] || fail "voice-mech changed: $1"; }
same 'text\n\n```\na   \n\n\n\nb\n```\n\nmore'                       # blank lines and trailing spaces inside a fence
same 'text\n\n~~~\nf(**kw); g(**kw)\n~~~\n\nmore'                    # a tilde fence is code too
same 'text\n\n  ~~~\n  a; b\n  ~~~\n\nmore'                           # a fence may sit up to three spaces in
same 'text\n\n   ~~~\n   a; b\n   ~~~\n\nmore'
same 'text\n\n   ```\n   a; b\n\n\n\n   c\n   ```\n\nmore'
same 'Of course not. We never agreed to that.'                       # an opener is only an opener when it stands alone
same 'Absolutely nothing changed.'
same 'Tom &amp; Jerry'                                               # the semicolon of an html entity
same '— Einstein'                                                    # a dash with nothing before it
same 'Feel free to run `npm test` to verify.'                         # a closing line that holds code is kept, code and all
same 'done.\nLet me know if you see `a; b` break'
[ "$(mech 'ship it.\nFeel free to reach out.')" = "ship it." ] || fail "voice-mech kept a stock closer"
[ "$(mech 'a\r\n\r\n```\r\nb\r\n```\r\n' | od -c | grep -c '\\r')" = 0 ] || fail "voice-mech output still has a CR in it"
[ "$(mech 'Certainly! Here it is.')" = "Here it is." ] || fail "voice-mech kept a stock opener"
[ "$(mech 'Of course, here it is.')" = "here it is." ] || fail "voice-mech left a comma behind a stock opener"

# voice-fix, with a stub rewriter so no model is called
agentish="here is a comprehensive summary of the changes I made to the authentication module"
youish="ok so yeah lets just ship it and see what breaks lol, i mean it's fine"
fix() { # draft rewrite: final text on stdout, the trajectory in $tmp/fix.err
  printf '%s' "$2" > "$tmp/rewrite.txt"
  printf '%s\n' "$1" | node "$here/bin/voice-fix" --rounds 1 --rewriter "cat >/dev/null; cat '$tmp/rewrite.txt'" 2>"$tmp/fix.err"
}
took() { [ "$(fix "$1" "$2")" = "$2" ] || fail "voice-fix threw out a good rewrite ($3): $(grep kept_facts "$tmp/fix.err")"; }
kept() { [ "$(fix "$1" "$2")" = "$1" ] || fail "voice-fix accepted a bad rewrite ($3)"; }
took "$agentish, it took 1.5 hours and cost 1,000." "$youish. took 1.5 hours and cost 1,000" "a decimal that survived"
kept "$agentish, it took 1.5 hours." "$youish. took 11.5 hours" "1.5 is not inside 11.5"
kept "$agentish, it took 1.5 hours." "$youish. took 1x5 hours" "the dot in 1.5 is a dot"
# a number is compared as a whole token, so one that changed is one that was lost
kept "$agentish, it took 1.5 hours." "$youish. took 1.5.1 hours" "1.5 became 1.5.1"
kept "$agentish, it took 1.5 hours." "$youish. took 2.1.5 hours" "1.5 became 2.1.5"
kept "$agentish, it took 3 hours." "$youish. took 3.5 hours" "3 became 3.5"
kept "$agentish, it cost 1,000 overall." "$youish. cost 1,000,000 overall" "1,000 became 1,000,000"
took "$agentish, now on v1.5 overall." "$youish. now on v1.5" "v1.5 carries the number 1.5"
took "Certainly! $agentish." "$youish" "the first word of the draft is not a name"
took "$(printf '# Overview\n- Improved the comprehensive summary\n- Added the authentication module')" "$youish" "the first word of a heading or bullet is not a name"
kept "$agentish, as agreed with Sarah." "$youish" "a name in the middle of a sentence"
kept "$agentish, as agreed with Jane Doe." "$youish, jane agreed" "the second word of a full name"
kept "$agentish, all completed." "" "an empty rewrite"

# a missing claude command and a broken ignore line say what to do instead of dumping a stack
nodebin="$(command -v node)"; mkdir -p "$tmp/nopath"
echo "$agentish." | PATH="$tmp/nopath" "$nodebin" "$here/bin/voice-fix" --rounds 1 >/dev/null 2>"$tmp/noclaude.err" && fail "voice-fix succeeded with no rewriter"
grep -q -- '--rewriter' "$tmp/noclaude.err" || fail "voice-fix without claude does not point at --rewriter"
grep -q 'spawnSync' "$tmp/noclaude.err" && fail "voice-fix without claude dumps a stack trace"
printf '[bot\n' > "$VOICE_SCORE_HOME/ignore"
node "$here/bin/voice-score" corpus --out "$tmp/c2.jsonl" >/dev/null 2>"$tmp/ignore.err" && fail "a broken ignore line was accepted"
grep -q 'ignore' "$tmp/ignore.err" && ! grep -q '^    at ' "$tmp/ignore.err" || fail "a broken ignore line dumps a stack trace"
printf '^\\[bot\\]\n' > "$VOICE_SCORE_HOME/ignore"

# --help prints usage and does nothing else (the empty path keeps voice-fix from reaching a rewriter)
for c in voice-score voice-mech voice-fix; do
  PATH="$tmp/nopath" "$nodebin" "$here/bin/$c" --help </dev/null 2>&1 | grep -q "usage" || fail "$c --help prints no usage"
  PATH="$tmp/nopath" "$nodebin" "$here/bin/$c" --help </dev/null >/dev/null 2>&1 || fail "$c --help exits non-zero"
done
echo "ok: corpus filters, train, score, explain, mech, fix"
