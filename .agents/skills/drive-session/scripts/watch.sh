#!/usr/bin/env bash
# Watch a session's context use; at THRESHOLD% or more send MSG (a /compact).
# Usage: watch.sh --session-id ID --window TOKENS (--msg TEXT | --msg-file FILE)
#                 [--threshold 60] [--interval 1800] [--min-interval 120]
#                 [--queue-wait 7200] [--log FILE] [--once] [--dry-run]
#                 [--dynamic [--focus-model haiku]]
# Check times adapt: at most INTERVAL apart; sooner when the growth since the
# last check would pass THRESHOLD before then; every MIN-INTERVAL while over
# THRESHOLD and not yet compacted.
# A busy session gets MSG queued (Claude Code runs it when the turn ends).
# A draft, overlay or copy mode means: log why, try again next check.
# --dynamic: focus.py adds a model-written "Also keep: ..." line after MSG;
# on any failure MSG goes alone.
# Lock, default log and the start command live in STATE_DIR
# (default ~/.local/state/drive-session), never /tmp: macOS deletes /tmp files
# nobody touched for a few days, and a watcher lives as long as its session.
# One watcher per session id: a second one exits 4 while the first lives.
# Runs until the session is gone (3 failed lookups in a row), then exits 2.
set -u
unset TMUX
HERE="$(cd "$(dirname "$0")" && pwd)"
ARGS=("$@")

SID='' WINDOW='' MSG='' THRESHOLD=60 INTERVAL=1800 MIN_INTERVAL=120
QUEUE_WAIT=7200 LOG='' ONCE=0 DRY='' DYNAMIC=0 FOCUS_MODEL=haiku
while [[ $# -gt 0 ]]; do
  case $1 in
    --session-id) SID=$2; shift 2 ;;
    --window) WINDOW=$2; shift 2 ;;
    --msg) MSG=$2; shift 2 ;;
    --msg-file) MSG=$(<"$2"); shift 2 ;;
    --threshold) THRESHOLD=$2; shift 2 ;;
    --interval) INTERVAL=$2; shift 2 ;;
    --min-interval) MIN_INTERVAL=$2; shift 2 ;;
    --queue-wait) QUEUE_WAIT=$2; shift 2 ;;
    --log) LOG=$2; shift 2 ;;
    --once) ONCE=1; shift ;;
    --dry-run) DRY=--dry-run; shift ;;
    --dynamic) DYNAMIC=1; shift ;;
    --focus-model) FOCUS_MODEL=$2; shift 2 ;;
    *) echo "unknown arg $1" >&2; exit 64 ;;
  esac
done
[[ -n $SID && -n $WINDOW && -n $MSG ]] || { sed -n '2,18p' "$0" >&2; exit 64; }
STATE_DIR=${DRIVE_SESSION_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/drive-session}
mkdir -p "$STATE_DIR/locks"
LOG=${LOG:-$STATE_DIR/watch-$SID.log}

# Two watchers on one session would both /compact it.
LOCK="$STATE_DIR/locks/$SID.pid"
take_lock() {
  local pid
  (set -o noclobber; echo $$ >"$LOCK") 2>/dev/null && return
  pid=$(<"$LOCK")
  # pid alive AND still a watcher for this id; guards against pid reuse
  if kill -0 "$pid" 2>/dev/null && ps -p "$pid" -o command= | grep -q -- "$SID"; then
    echo "watcher pid $pid already drives $SID (lock $LOCK); stop it first" >&2
    exit 4
  fi
  rm -f "$LOCK"
  (set -o noclobber; echo $$ >"$LOCK") 2>/dev/null \
    || { echo "lost lock race for $SID" >&2; exit 4; }
}
if [[ -z $DRY ]]; then
  take_lock
  # The exact restart command, for whoever finds this watcher dead.
  printf '%q ' bash "$HERE/watch.sh" "${ARGS[@]}" >"$STATE_DIR/watch-$SID.cmd"
  trap 'rm -f "$LOCK"; kill $(jobs -p) 2>/dev/null' EXIT
  trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fi

log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

# Prints: PANE TOKENS TRANSCRIPT NLIVE. Fails when session not live.
# One id can be live in two processes (a resumed copy); newest registry update wins.
lookup() {
  python3 "$HERE/find-sessions.py" --json "$SID" | python3 -c '
import json, sys
live = [s for s in json.load(sys.stdin) if s["session_id"] == sys.argv[1]]
if not live:
    sys.exit(1)
s = max(live, key=lambda s: s["updated_at"])
print(s["pane"] or "-", s.get("context_tokens") or "?", s["transcript"] or "-", len(live))
' "$SID"
}

boundaries() { grep -c '"compact_boundary"' "$1" 2>/dev/null || echo 0; }

# True when a /compact already sits in the pane's queue (sent by anyone).
# A past /compact also shows as "❯ /compact ..." in the history, so require
# the "Queued" marker under it, before the next prompt or reply line.
compact_queued() {
  tmux capture-pane -p -t "$1" 2>/dev/null | perl -pe 's/\xc2\xa0/ /g' | awk '
    /^❯ \/compact/ { f = 1; next }
    f && /Queued/ { q = 1 }
    /^(❯|⏺)/ { f = 0 }
    END { exit !q }'
}

# True when a user row after transcript line N holds the send as pasted text:
# the session got it as a chat message and the command never ran.
pasted_since() {
  tail -n +"$(( $2 + 1 ))" "$1" | python3 -c '
import json, re, sys
for line in sys.stdin:
    try: r = json.loads(line)
    except ValueError: continue
    if r.get("type") != "user": continue
    c = json.dumps(r.get("message", {}).get("content"))
    if re.search(r"<pasted_content[^>]*>(\\n|\s)*/compact", c): sys.exit(0)
sys.exit(1)'
}

# After a /compact send, wait up to SECS for a new compact_boundary row.
# A queued send waits for the turn to end, so it gets the long wait.
confirm_compact() {
  local tr=$1 before=$2 lines=$3 secs=$4 i
  for i in $(seq $(( secs / 10 ))); do
    sleep 10
    if (( $(boundaries "$tr") > before )); then
      log "compact confirmed: $(grep '"compact_boundary"' "$tr" | tail -1 | python3 -c '
import json, sys
m = json.loads(sys.stdin.read())["compactMetadata"]
print(m.get("preTokens"), "->", m.get("postTokens"))') tokens"
      return 0
    fi
    if pasted_since "$tr" "$lines"; then
      log "WARNING send arrived as pasted text, /compact did not run"
      return 1
    fi
  done
  log "WARNING no compact_boundary ${secs}s after send; check pane"
  return 2
}

# Sets OUT to MSG, plus the focus line when it comes back clean.
build_msg() {
  local tr=$1 extra rc
  OUT=$MSG
  extra=$(python3 "$HERE/focus.py" --model "$FOCUS_MODEL" "$tr" 2>&1); rc=$?
  if (( rc )); then log "dynamic focus failed ($extra); sending fixed text"
  elif [[ -z $extra ]]; then log "dynamic focus: nothing to add"
  else OUT="$MSG $extra"
  fi
}

# Sets NEXT (seconds to the next check).
MISSES=0 PREV_T='' PREV_AT=''
check_once() {
  local pane tokens tr nlive pct now need why busy before lines err rc
  NEXT=$INTERVAL
  if ! read -r pane tokens tr nlive < <(lookup); then
    MISSES=$((MISSES + 1))
    (( MISSES >= 3 )) && { log "session $SID gone, exiting"; exit 2; }
    log "session $SID not found ($MISSES/3)"; NEXT=$MIN_INTERVAL; return
  fi
  MISSES=0
  (( nlive > 1 )) && log "note: id live in $nlive processes, using newest ($pane)"
  [[ $tokens == '?' ]] && { log "pane=$pane cannot read context from transcript"; return; }
  now=$(date +%s); pct=$(( tokens * 100 / WINDOW ))
  log "pane=$pane context ${pct}% ($tokens tokens), threshold ${THRESHOLD}%"

  if (( pct < THRESHOLD )); then
    # Growth since the last check predicts when the threshold falls; look
    # again at half that time, so fast growth cannot pass it between checks.
    # No growth figure yet (first check, or just after a compact, when a
    # session often re-reads its files in a burst): look again soon.
    NEXT=$(( INTERVAL / 3 > MIN_INTERVAL ? INTERVAL / 3 : MIN_INTERVAL ))
    if [[ -n $PREV_T ]] && (( tokens > PREV_T && now > PREV_AT )); then
      need=$(( THRESHOLD * WINDOW / 100 - tokens ))
      NEXT=$(( need * (now - PREV_AT) / (tokens - PREV_T) / 2 ))
      (( NEXT < MIN_INTERVAL )) && NEXT=$MIN_INTERVAL
      (( NEXT > INTERVAL )) && NEXT=$INTERVAL
    fi
    PREV_T=$tokens PREV_AT=$now
    return
  fi

  NEXT=$MIN_INTERVAL
  if compact_queued "$pane"; then log "a /compact is already queued in $pane; not sending"; return; fi
  why=$("$HERE/send.sh" --dry-run --queue "$pane" x 2>&1) \
    || { log "not sent this check, ${why#not idle: }"; return; }
  busy=''
  "$HERE/send.sh" --dry-run "$pane" x >/dev/null 2>&1 || busy=1
  before=$(boundaries "$tr")
  OUT=$MSG
  (( DYNAMIC )) && build_msg "$tr"
  # The focus call takes time; a compact sent from elsewhere may have run.
  if (( $(boundaries "$tr") > before )); then
    log "a compact ran meanwhile; not sending"; PREV_T=''; return
  fi
  lines=$(wc -l <"$tr")
  err=$("$HERE/send.sh" $DRY --queue "$pane" "$OUT" 2>&1); rc=$?
  case $rc in
    0) log "sent${busy:+ (queued, session busy)}: $OUT ${err:+($err)}"
       [[ -n $DRY || $OUT != /compact* ]] && return
       confirm_compact "$tr" "$before" "$lines" "$( [[ -n $busy ]] && echo "$QUEUE_WAIT" || echo 900 )"
       PREV_T='' ;;
    5) log "WARNING send not submitted: $err" ;;
    3) log "not sent this check, ${err#not idle: }" ;;
    *) log "send failed rc=$rc: $err" ;;
  esac
}

# Short sleeps against a wall-clock deadline: a sleeping laptop pauses a long
# `sleep`, which would push the check hours late after wake.
wait_until() {
  local left
  while left=$(( $1 - $(date +%s) )); (( left > 0 )); do
    sleep $(( left < 30 ? left : 30 )) & wait $!
  done
}

log "start session=$SID window=$WINDOW threshold=${THRESHOLD}% interval=${MIN_INTERVAL}-${INTERVAL}s dry=${DRY:-no} dynamic=$( ((DYNAMIC)) && echo "$FOCUS_MODEL" || echo no) state=$STATE_DIR"
while true; do
  check_once
  (( ONCE )) && exit 0
  log "next check in ${NEXT}s"
  wait_until $(( $(date +%s) + NEXT ))
done
