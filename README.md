# voice-score

does this read like you wrote it, or like an ai did?

if you work with coding agents all day, you already have a huge pile of your own writing on disk: every message you typed to claude code or codex, sitting right next to everything the agent wrote back. that's a labeled dataset. voice-score turns it into a small local model that tells you whether a draft sounds like you, and more usefully, *which words and habits* make it sound like an agent.

no gpu, no api, no network (the optional `voice-fix` is the one exception, see below). it's a 1990s-style authorship classifier (character n-grams plus a few shape stats, logistic regression). it trains in seconds and scores instantly. your data and your model never leave your machine.

## quick start

needs node 18+.

```sh
npm i -g @royashbrook/voice-score   # puts voice-score, voice-mech and voice-fix on your path
voice-score setup                   # build your corpus + train your model
voice-score explain draft.md
```

or without installing: `npx @royashbrook/voice-score setup`, and `npx -p @royashbrook/voice-score voice-mech` for the other two.

`explain` gives you a score and the fix list:

```json
{
 "p_you": 0.44,
 "verdict": "agent",
 "toward_agent": [{ "word": "additionally,", "push": -0.31 }, { "word": "**key", "push": -0.22 }],
 "toward_you": [{ "word": "so", "push": 0.12 }],
 "shape": [{ "stat": "bold_rate", "value": 0.04, "push": -0.4 }]
}
```

fix what it names, score again. one pass on a blog post of mine took it from 0.69 to 0.89 on my own model, mostly by dropping bold and splitting long sentences. (the example above is made up for the shape.)

## what setup does

1. **corpus**: reads `~/.claude/projects` and `~/.codex/sessions`. what you typed is labeled `you`, what the agent wrote is labeled `agent`. it skips anything a program wrote into your prompt: sub-agent and helper prompts, codex `exec` runs, harness reminders, slash commands, and messages with a fenced code block (three backticks). a paste with no fence around it, a stack trace or someone else's email, still counts as you.
2. **train**: fits the model and prints accuracy on 10% of your text it held back.

it all goes in `~/.voice-score` (or `$VOICE_SCORE_HOME`), readable only by you on mac and linux. on windows it gets your normal user folder permissions. with fewer than ~200 messages on either side it refuses to train, because the model would be guessing (`--force yes` if you want it anyway).

## the one thing to check

tools that type into your prompt look exactly like you. a notification bot, a hook, a scheduler. `corpus` prints your most repeated openings, because a person rarely starts ten messages the same way. if one of them is a tool, add a regex that matches it to `~/.voice-score/ignore` (one per line, a line starting with `#` is a comment) and run `setup` again.

the openings are shown cut to 20 characters with numbers turned into `#`, so they are a hint, not a line to paste. for an opening shown as `"[bot] job # finished"` the ignore line would be `^\[bot\] job`.

on my machine that was about half of "my" messages the first time. worth the 30 seconds.

## commands

| command | what it does |
|---|---|
| `setup [--since 2026-01-01]` | corpus + train |
| `corpus [--since D] [--min 15] [--max 3000]` | extract your turns and the agent's |
| `train [files...] [--holdout 0.1] [--epochs 6]` | train on the corpus (or any jsonl of `{"role": "you", "text": "..."}` lines. only the role `you` counts as you, any other role counts as the agent) |
| `score [file]` | `{"p_you", "verdict"}` for a file or stdin |
| `explain [file]` | the score, plus the words and shape stats that pushed it |
| `eval <file>` | accuracy on a labeled jsonl |
| `voice-mech [file] [--lowercase yes]` | free, deterministic cleanup: em-dashes, bold, semicolons, "Certainly!", "however" and friends. fixed patterns that do not read for meaning, so read what it changed. code in fences and backticks is left alone, and windows line endings (CRLF) come out as LF everywhere |
| `voice-fix [file] [--style notes.md]` | explain, have a model rewrite against the fix list, rescore, up to 3 rounds. throws out any round that drops a number or a capitalized word from the middle of a sentence. a number is its digits with their inner dots and commas, so `1.5` turned into `1.5.1` or `3` into `3.5` counts as dropped, while a sign or unit around it (`v1.5`, `$5`, `50%`) is not checked. a name that starts a sentence and a link are not checked either, so read the result |

`voice-fix` uses `claude -p` by default, which means **the draft (and your `--style` notes) go to anthropic** like any other claude code prompt, and that `voice-fix` needs the `claude` command installed and signed in. everything else in this tool stays local. `--rewriter "<cmd>"` swaps in any shell command that reads a prompt on stdin and prints text, a local model included.

## honest limits

- **under ~80 characters the score is a coin toss.** it says so.
- **it scores shape, not truth.** a draft can sound exactly like you and be wrong.
- **it only knows the registers you gave it.** trained on chat, it will be less sure about a blog post or an email. treat the number as a guide, not a gate.
- **if your agents already write like you** (custom voice instructions), the agent side of your corpus is an imitation of you. that makes the model sharper at catching near-misses, and less sure about plain assistant prose.
- **your model is a fingerprint of how you write.** it's weights, not text, but don't publish it.

## as an agent skill

`SKILL.md` makes this a skill for claude code or codex. install the commands globally first (`npm i -g @royashbrook/voice-score`), then copy `SKILL.md` into a `voice-score` folder where your agent reads skills. for claude code:

```sh
mkdir -p ~/.claude/skills/voice-score
cp "$(npm root -g)/@royashbrook/voice-score/SKILL.md" ~/.claude/skills/voice-score/
```

then the agent runs `explain` on its own drafts before you see them, fixes the pushes, and tells you the score.

## tests

`npm test` runs an end-to-end check on fake transcripts. it needs bash and jq.

## license

MIT
