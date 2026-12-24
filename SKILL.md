---
name: voice-score
description: Score whether a draft reads like the user wrote it or like an AI assistant, and get the specific words and habits to fix. Use before handing the user any text they will send or sign as their own (email, post, message, PR description), or when they ask whether something "sounds like me".
metadata:
  version: 0.1.0
---

# voice-score

a local classifier trained on the user's own chat with coding agents: what they typed vs what the
agent wrote back. it answers one question, does this read like them, and names what doesn't.

## first use

the commands come from `npm i -g @royashbrook/voice-score` (voice-score, voice-mech, voice-fix). check
for a model at `~/.voice-score/model.json` (or `$VOICE_SCORE_HOME`). if there is none, run
`voice-score setup` and show the user the "most repeated openings" list it prints.
ask whether any of those are a tool rather than them. if so, add a regex per tool to
`~/.voice-score/ignore` and run setup again. the list shows each opening cut short with numbers
as `#`, so write a regex for it (`^\[bot\] job`), do not paste the line. do not skip this: bot and hook text in the "you" class
is the main way this model goes wrong.

## on a draft the user will send as their own

1. run `voice-mech` on it (free, deterministic cleanup). read the result, keep it only if nothing
   changed meaning.
2. run `voice-score explain` on it.
3. fix what `toward_agent` and the negative `shape` stats name. change wording and shape only.
   never drop a fact, number, name or link to raise the score.
4. score again. hand the user the draft WITH its score (`p_you`), so they can judge the number too.

`voice-fix` automates steps 2 and 3 with a model rewrite. its default rewriter is `claude -p`, so the
draft leaves the machine: say so if the text is sensitive. it only checks that numbers and
mid-sentence capitalized words survived, so compare names and links yourself. prefer hand edits on anything with
tables, links or code, where a rewrite can break structure.

## limits to say out loud

- under ~80 characters the score is not trustworthy either way.
- it measures the registers it was trained on. a blog post or formal email may score lower than
  chat even when it is right. a guide, not a gate.
- the model and corpus are the user's private data. never commit or upload them.
