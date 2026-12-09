---
name: drive-session
description: Use when the user asks to find, watch, drive, message, nudge or compact another running Claude Code session, named by session id, name, tmux location or a free-text description of what it is doing; also when a watcher or recurring check on another session is needed, or a compact on another session did not happen.
---

# Drive another Claude Code session

## Overview

The user names a target session loosely ("the session updating prod refs in S3") and a job in free form ("compact it every 30 min at 60%", "tell it to rebase when CI goes green"). You find the one live session, confirm it, agree the job, then run it with a watcher and report after each check.

Run this skill from the main session. Subagents do not have `ListAgents`, `SendMessage` to peers or `CronCreate`.

Scripts are in this skill's `scripts/` directory. Run them as `python3 scripts/find-sessions.py`, `bash scripts/send.sh` and `bash scripts/watch.sh`, with absolute paths. For private tmux sockets, see the `tmux` skill.

## 1. Find the session

```bash
python3 scripts/find-sessions.py --window 1000000 <id | name | tmux | description words>
```

- The source is `~/.claude/sessions/<pid>.json`, which every live Claude process writes: session id, name, `formerNames`, tmux pane, cwd. The script adds the transcript path, the context tokens, the latest "away summary" and the last prompt.
- Ranking is word overlap. It gives a shortlist, not an answer. Read the top candidates' `doing:` lines and judge the match yourself.
- **Forks and renames share names.** A fork keeps the parent's name, and a rename moves the old name to `formerNames`. Always identify the target by **session id**, never by name or tmux title.
- **One session id can be live in two processes** (a resumed copy). `watch.sh` uses the entry with the newest registry update and logs a note. If you are unsure, show the user both panes.
- Your own session also shows up (the `ListAgents` tool prints your own name). Exclude it.
- Show the user the match as `name · session id · tmux target · context % · what it is doing`. If two candidates are close, ask. Do not guess.

## 2. Agree the job

- **Plain instruction** (text for the session to act on): use `SendMessage` to the peer name that `ListAgents` shows. It arrives as a message. It does not execute a slash command.
- **Slash command or keys** (`/compact`, `/model`, and so on): use `bash scripts/send.sh [--wait SECS] PANE "TEXT"`. It types only when the pane is idle.
- **Compact requests: two modes.** The watcher sends the same text at every compact, for days, while the session moves on. So the text must never name a file, stage, run or agent that can go stale.
  - **Fixed (the default):** `scripts/compact-universal.txt`. It names only kinds of things that exist in almost every session (the goal, decisions, facts worked out, work in progress if any, open questions). The Claude that compacts reads the whole session and resolves each kind to what the session holds at that time. Show the user the text and pass it as `--msg-file`. If the user wants other priorities, write them as kinds, add "if any" to a kind that can go away, and never name an instance ("the tracker file in current use", never `progress.md`).
  - **Dynamic (only when the user asks):** add `--dynamic`. Once the pane is idle, `scripts/focus.py` runs `claude -p` (Haiku by default, `--focus-model` to change) on the end of the transcript and appends one line, `Also keep: <current specifics>`, to the fixed text. The fixed part always goes. Any failure (timeout, bad format, over 600 characters) sends the fixed text alone and logs why. The user confirms the fixed text and this rule, never the exact line. Each report quotes the `Also keep` part that was sent. Before you start, run `focus.py` once on the transcript and show the line, so the user sees what the model picks.
- Also confirm the threshold %, the check interval and the context window size. The status line may show it (for example `/1000k`). If it does not, a `compact_boundary` row's `preTokens` value above 200k proves a 1M window. Otherwise, ask.

## 3. Run it

Start the watcher in the private tmux server so it survives your turns:

```bash
SOCK=${TMPDIR:-/tmp}/claude-tmux-sockets/claude.sock; mkdir -p "$(dirname $SOCK)"
tmux -S $SOCK new -d -s watch-<ID8> "bash <abs>/scripts/watch.sh --session-id <ID> --window <N> \
  --threshold <P> --interval <MAX_SECS> --msg-file <abs>/scripts/compact-universal.txt [--dynamic]"
```

For custom text, write it to `~/.local/state/drive-session/msg-<ID8>.txt` and pass that file.

**The watcher is the guarantee; it lives as long as the target session.** It exits only after 3 failed lookups in a row (the session is gone), so it outlives your session, your report job and a restart of the target in another pane. Everything it needs for days goes in `~/.local/state/drive-session/` (`$DRIVE_SESSION_STATE` overrides): the lock, the log `watch-<ID>.log`, and `watch-<ID>.cmd`, the exact command that restarts it. Never put a message file, a log or a script for a watcher in `/tmp` or the scratchpad: macOS deletes `/tmp` files that nobody touched for a few days. A message file read once at start goes first, and a manual send that reads it later sends text without `/compact`, as a chat message.

**Check times adapt.** `--interval` is the longest gap. Below the threshold, the growth since the last check predicts when the threshold falls, and the next check comes at half that time (never sooner than `--min-interval`, default 120 s). With no growth figure yet (the first check, or the first check after a compact, when a session often re-reads its files in a burst), the next check comes after a third of `--interval`. Within 10 points of the threshold, no gap is longer than 10 minutes: a pause in growth there says nothing about the next burst. A session that grows 25% in 30 minutes is then caught a few percent over the threshold, not 20% over. Over the threshold, the watcher tries every `--min-interval` until a compact is confirmed. Waits run against the wall clock in short sleeps, so a check missed while the laptop slept runs within 30 s of wake.

`<ID8>` is the first 8 characters of the target session id. Other watchers can run on the same private tmux server, so every name comes from the target id: the tmux session, the message file, the log. Then a tmux name tells you which session a watcher drives, and a restart cannot kill a different watcher. Before you start, run `tmux -S $SOCK ls`. A watcher with a name like `compact-watch` does not show its target, so read its command with `tmux -S $SOCK list-panes -a -F '#{session_name} #{pane_start_command}'`.

`watch.sh` holds a lock per target session id (`~/.local/state/drive-session/locks/<ID>.pid`). A second watcher for the same id exits with code 4 and names the pid that holds the lock. That is correct: two watchers on one session both send `/compact`. Stop the old watcher first, or keep it. `--dry-run` skips the lock, so you can test next to a live watcher.

Put the text in a file and pass `--msg-file`, so quotes in the text cannot break the command. The watcher reads the file once at start. To change the text, edit the file and restart the watcher. Test first with `--once --dry-run`. The watcher finds the pane again from the registry on each check, so a session resumed in a new pane is still followed.

**Sending at the threshold.** A busy session gets the text queued: Claude Code shows `Queued`, and runs the queued `/compact` as a command when the turn ends. Waiting for an idle moment instead can take longer than the whole check gap. A draft, an overlay or copy mode blocks the send; the watcher logs `not sent this check, <reason>` and tries again at the next short check. Before it types, it skips when a `/compact` is already queued in the pane (a `❯ /compact` line with `Queued` under it) when a compact is running (`Compacting conversation` on screen: its `compact_boundary` row is written only at the end), and when a compact ran during the focus call, so a manual send and the watcher never compact twice. The running check comes last, right before typing: a queued compact can start during the focus call, and text typed then queues a second compact behind it.

**Spend limit (only when the user asks):** `--stop-at-cost USD`. Each check reads the spend from the pane's status line (the last `$1,234.56` on screen), and while a limit is set no check gap is longer than 10 minutes. At the limit the watcher presses Esc to end the current turn, clears the prompt (Esc can put queued messages back into it), and sends the stop text (`--stop-msg-file`, or a built-in text: stop all work, stop agents and shells, push and deploy nothing, write a short state note, wait). The status line can vanish from the screen for hours (seen while the agents panel was open under the prompt). Then the watcher estimates the spend from the `spend $X` readings in its log: the last reading plus the rate over the hour before it, logged as `spend not shown; estimated $X`. The limit acts on the estimate too. It sends the stop once: the marker `stopped-<ID>` in the state directory blocks a resend, also after a restart. Delete the marker to arm the limit again. Compact watching goes on after a stop.

After a send the watcher logs `compact confirmed: pre -> post` or a WARNING (it waits 15 minutes after an idle send, `--queue-wait` seconds, default 2 hours, after a queued one). A logged `sent` line proves only that keys were typed. The compact ran only when a new `compact_boundary` row appears in the transcript. If the send arrived as pasted text, the watcher logs a WARNING and the next short check sends again.

## Sending a long slash command

A long burst of keys can reach Claude Code as one paste. A paste is plain text: a `/compact Keep: …` inside it goes to the model as a chat message, and the command never runs. The session usually answers that it "arrived as pasted text". Short texts got through and long ones did not, which points to a size or speed threshold for paste detection; the exact limit is not known.

`send.sh` types every slash command in three steps, and only this order works:

1. The command word and a space: `/compact `.
2. The rest of the text. It may land as `[Pasted text #N]`; after a typed command and space, that is a valid argument.
3. Enter, as a separate key after a pause.

Two orders fail. `/compact` with no space glues the paste to the word (`/compact[Pasted text +1 lines]`), which is no command, and the Enter goes into the paste, so the text sits unsent in the prompt. One burst for the whole text turns the slash into pasted text.

`send.sh` checks the prompt before Enter (the command word must still be there) and after Enter (the prompt must be empty). Each check looks up to 5 times, 1 second apart: a capture taken while the screen redraws (a new turn, subagent output) can miss the prompt line. On a failure it clears the prompt and exits 5. `C-u` deletes one wrapped line only, so the clear repeats `End` `C-u` until the prompt is empty. Two presses on a 6-line text left 4 lines behind, cut mid-sentence, in the user's prompt. To check a manual send, read the transcript, not the pane: a `compact_boundary` row means it ran, and a user row that starts with `<pasted_content>` followed by `/compact` means it did not.

**Report job (visibility only):** `CronCreate` a recurring job, every 30 minutes at an off minute. It reads the new log lines and tells the user in 1-3 lines: context %, whether a send happened, and any "not sent" or WARNING line. It also checks that the watcher process lives; if not, it runs the command in `watch-<ID>.cmd` again inside the private tmux server and says so. If context is at or over the threshold with no send, capture the pane with `-e`, find the cause and fix it.

A cron job lives only while your session is open and expires after 7 days, silently. When you create the report job, also create a one-shot renewal job for day 6 whose prompt creates a fresh report job and a fresh renewal job, then deletes the old report job. Tell the user both limits: the reports stop if your session closes, the watcher does not.

## Idle rules (why `send.sh` is shaped this way)

| Signal | Use it? |
|---|---|
| tmux `#{pane_in_mode}` = 1 (copy mode, the user scrolled back) | Busy. `capture-pane` still shows the normal screen, but typed keys run as copy-mode commands, so the text is lost and tmux prints `not in a mode` for each key. |
| Registry `status` | **No.** It stays `busy` while background agents run, even when the prompt is free. |
| `esc to interrupt` or a spinner line `… (1m 5s` | Busy. `send.sh --queue` types anyway: the text waits in the queue and runs at the end of the turn. |
| `Esc to close` or a permission question | Overlay open. The keys would go into the overlay. |
| Text after `❯` | Draft, **unless it is dim** (`ESC[2m`). Dim text is a placeholder suggestion. Strip it before you test. |
| Status-line % | **No.** It sometimes disappears. Use transcript usage. |

## Common mistakes

- **The watcher runs inside a private tmux server, so `$TMUX` points bare `tmux` calls at the wrong server.** You get "can't find pane", which the log shows as "not idle" forever. Both scripts `unset TMUX`.
- **Stale context after a compact.** Until the next reply, the last usage row still shows the old size. The `compact_boundary` row's `postTokens` value replaces it. Without this rule, the watcher compacts twice.
- **`<synthetic>` assistant rows or zero usage** (API errors) are not real readings. The scripts skip them.
- **Joined log reasons.** Each skip has its own reason (`working`, `typed draft in prompt`, `overlay…`). Read the reason before you "fix" the timing.
- **A `sent` line taken as a compact.** It only means keys went out. Before you report a compact, find the new `compact_boundary` row, and check its time is after the send: a later manual compact also satisfies a count-only check.
- **Matching `❯ ` with a plain space.** Claude Code puts a no-break space (bytes `c2 a0`) after the `❯`. A check for `❯ /compact ` then never matches, and every send fails before Enter. `send.sh` turns it into a plain space. Check with `xxd` before you trust a match on the prompt line.
- **Finding the watcher with `pgrep -f watch.sh`.** The tmux server's own command line also holds the watcher's start command, so the first match can be the server. Match `^bash .*watch.sh --session-id <ID>`.
- **Killing a `send.sh` that has a `sleep` child.** The orphaned `sleep` keeps the watcher's command substitution open until it ends. Kill the `sleep` first, then `send.sh`.
- **Filtering the transcript by time in the wrong zone.** Transcript timestamps are UTC. A local-time filter can skip the compact you are looking for.
- **A real draft blocks every check.** Tell the user once which pane holds it. After that, report `blocked by your draft` in one line. Do not repeat the full explanation.
- **Typing with a real draft present** adds your text to the user's draft. Never clear a draft without asking.
- **The focus model guesses when its input is thin.** A last reply that is only a zero-width space, or a pasted error cut short, made Haiku invent a cause ("expired credentials") that the session never stated. `focus.py` skips blank replies and keeps long pastes. If a dynamic line looks wrong, read the excerpt (`excerpt()` in `focus.py`) before you blame the model.
