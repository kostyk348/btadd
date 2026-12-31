#!/bin/sh
# smoke.sh — end-to-end check of btadd against a real tadd daemon.
#   BIN=./target/btadd TADD_BIN=tadd TADD_DIR=~/.local/opt/tadd scripts/smoke.sh
set -eu

BIN="${BIN:-./target/btadd}"
TADD_BIN="${TADD_BIN:-$(command -v tadd || true)}"
TADD_DIR="${TADD_DIR:-$HOME/.local/opt/tadd}"
SHELL_BIN="${SHELL_BIN:-/bin/bash}"

fail() { echo "SMOKE FAIL: $*" >&2; exit 1; }

[ -x "$BIN" ] || fail "no binary at $BIN (build: blood build btadd.main -o target/btadd)"
[ -n "$TADD_BIN" ] && [ -x "$TADD_BIN" ] || fail "no tadd binary (set TADD_BIN)"
[ -f "$TADD_DIR/tadd.bash" ] || fail "no shell integration at $TADD_DIR/tadd.bash (set TADD_DIR)"

TMP="${TMPDIR:-/tmp}/btadd-smoke.$$"
mkdir -p "$TMP"
SOCK="$TMP/tadd.sock"
DAEMON_PID=""
cleanup() {
  if [ -n "$DAEMON_PID" ] && kill -0 "$DAEMON_PID" 2>/dev/null; then
    kill "$DAEMON_PID" 2>/dev/null || true
    wait "$DAEMON_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

echo "[1] start a private tadd daemon"
"$TADD_BIN" --socket "$SOCK" --state "$TMP/world.json" --shell "$SHELL_BIN" --cols 100 --rows 30 \
  >"$TMP/daemon.out" 2>"$TMP/daemon.err" &
DAEMON_PID=$!
i=0
while [ $i -lt 100 ]; do [ -S "$SOCK" ] && break; i=$((i + 1)); sleep 0.05; done
[ -S "$SOCK" ] || fail "daemon socket did not appear: $(cat "$TMP/daemon.err" 2>/dev/null)"

echo "[2] ping / list"
"$BIN" --sock "$SOCK" ping | grep -qx pong || fail "ping"
"$BIN" --sock "$SOCK" list | grep -q '^main' || fail "list: main session missing"

echo "[3] session with OSC 133 shell integration"
printf 'source %s/tadd.bash\n' "$TADD_DIR" > "$TMP/rc"
"$BIN" --sock "$SOCK" blocks --limit 1 >/dev/null 2>&1 || true
TADDRC="$TMP/rc"
# Create the session through taddctl when available, else through the daemon socket directly.
TADDCTL="${TADDCTL:-$(command -v taddctl || true)}"
[ -n "$TADDCTL" ] || fail "no taddctl binary (set TADDCTL)"
"$TADDCTL" --sock "$SOCK" new --name agent --shell "$SHELL_BIN" --cols 100 --rows 30 \
  --argv "$SHELL_BIN --noprofile --rcfile $TADDRC -i" >/dev/null || fail "session.new agent"
i=0
while [ $i -lt 100 ]; do
  if "$BIN" --sock "$SOCK" --session agent blocks --limit 5 2>/dev/null | grep -q '	-	'; then break; fi
  i=$((i + 1)); sleep 0.05
done

echo "[4] run: output and exit code"
OUT="$("$BIN" --sock "$SOCK" --session agent run 'echo hello-from-btadd; uname -s')" || fail "run echo failed"
echo "$OUT" | grep -q 'hello-from-btadd' || fail "run output missing: $OUT"
echo "$OUT" | grep -q 'Linux' || fail "run output missing uname: $OUT"
RC=0
"$BIN" --sock "$SOCK" --session agent run 'false' >/dev/null 2>&1 || RC=$?
[ "$RC" -eq 1 ] || fail "run false: rc=$RC, want 1"
RC=0
"$BIN" --sock "$SOCK" --session agent run 'sh -c "exit 7"' >/dev/null 2>&1 || RC=$?
[ "$RC" -eq 7 ] || fail "run exit 7: rc=$RC, want 7"

echo "[5] blocks / block / snap / search"
"$BIN" --sock "$SOCK" --session agent blocks --limit 5 | grep -q 'false' || fail "blocks: no false block"
ID="$("$BIN" --sock "$SOCK" --session agent blocks --limit 5 --json | grep -o '"id":"p0-b[0-9]*"' | head -1 | cut -d'"' -f4)"
[ -n "$ID" ] || fail "blocks --json: no id"
"$BIN" --sock "$SOCK" --session agent block "$ID" | grep -q '^id: ' || fail "block detail"
"$BIN" --sock "$SOCK" --session agent snap | grep -q 'hello-from-btadd' || fail "snap: screen text missing"
"$BIN" --sock "$SOCK" --session agent snap --scrollback | grep -q 'hello-from-btadd' || fail "snap --scrollback"
"$BIN" --sock "$SOCK" --session agent search hello-from-btadd --limit 5 | grep -q 'hello-from-btadd' || fail "search"

echo "[6] errors are explained, not crashed"
if "$BIN" --sock "$SOCK" --session agent run >/dev/null 2>"$TMP/err"; then fail "run without a command should fail"; fi
grep -q 'btadd:' "$TMP/err" || fail "no btadd: message"
if "$BIN" --sock "$TMP/nope.sock" ping >/dev/null 2>"$TMP/err2"; then fail "bad socket should fail"; fi
grep -q 'cannot connect to tadd' "$TMP/err2" || fail "bad socket message: $(cat "$TMP/err2")"

echo "SMOKE OK (btadd against a private tadd daemon)"
