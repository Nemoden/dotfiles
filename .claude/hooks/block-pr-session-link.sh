#!/usr/bin/env bash
# PreToolUse(Bash) guard. Block writing a pull request description that
# holds a Claude Code session link (https://claude.ai/code/session_...).
#
# Guards: gh pr create, gh pr edit, gh api ... pulls (a PR body write).
# Looks at the command text AND at every existing file the command names
# (--body-file X, -F X, --input X, "$(cat X)", < X), because the body
# usually travels in a file. Simple NAME=value assignments made earlier in
# the same command are expanded, so --body-file "$D/body.md" resolves.
#
# Not covered: gh pr create --fill (body comes from commit messages).
#
# Reads hook JSON on stdin, exits 2 with reason to deny.

input=$(cat)

printf '%s' "$input" | python3 -c '
import json, os, re, sys

NEEDLE = "https://claude.ai/code/session_"
MAX_BYTES = 2_000_000

try:
    data = json.load(sys.stdin)
except ValueError:
    sys.exit(0)
cmd = (data.get("tool_input") or {}).get("command") or ""
cwd = data.get("cwd") or os.getcwd()

# gh must stand where a command starts (line start, after ; & | ( or the
# shell words do/then), so prose that only mentions "gh pr edit" passes.
GH_PR_WRITE = (
    r"(?:^|[;&|(\n]|\bdo\b|\bthen\b)\s*(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*"
    r"gh\s[^\n;|&]*\b(?:pr\s+(?:create|edit)\b|api\b[^\n;|&]*pulls)"
)
if not re.search(GH_PR_WRITE, cmd):
    sys.exit(0)


def deny(where):
    sys.stderr.write(
        "BLOCKED: pull request description holds a Claude Code session link ("
        + NEEDLE + "...), found in " + where + ".\n"
        "Remove the link from the description, then run the command again.\n"
    )
    sys.exit(2)


if NEEDLE in cmd:
    deny("the command text")

env = dict(os.environ)
for name, value in re.findall(r"(?:^|[\s;&|(])([A-Za-z_][A-Za-z0-9_]*)=([^\s;&|)]*)", cmd):
    value = value.strip("\"\x27")
    env[name] = re.sub(
        r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", lambda m: env.get(m.group(1), ""), value
    )

seen = set()
for token in re.split(r"[\s\"\x27()<>;|&=`]+", cmd):
    token = token.lstrip("@")
    if not token or token.startswith("-"):
        continue
    path = re.sub(
        r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", lambda m: env.get(m.group(1), ""), token
    )
    path = os.path.expanduser(path)
    if not os.path.isabs(path):
        path = os.path.join(cwd, path)
    if path in seen or not os.path.isfile(path):
        continue
    seen.add(path)
    try:
        if os.path.getsize(path) > MAX_BYTES:
            continue
        with open(path, "rb") as handle:
            if NEEDLE.encode() in handle.read():
                deny(path)
    except OSError:
        continue

sys.exit(0)
'
