#!/usr/bin/env bash
# Stopping `bloodyfixer local` must stop everything it started.
# Usage: tests/interrupt.sh path/to/bloodyfixer
set -euo pipefail
set -m # Each background job gets its own process group, as in a terminal.
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(cd "$(mktemp -d)" && pwd -P)
TAG=98$$
trap 'pkill -f "sleep $TAG" || true; cd /; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/home"
fail() { echo "FAIL: $1" >&2; exit 1; }

# An agent that ignores a polite stop, with a detached child and a grandchild.
cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
trap '' INT TERM HUP
cat > /dev/null
nohup sleep ${TAG}1 > /dev/null 2>&1 &
bash -c 'sleep ${TAG}2 & wait' &
touch "$T/started"
sleep ${TAG}3
S
cat > "$T/bin/gh" <<'S'
#!/usr/bin/env bash
case "$*" in
  *issues/5) echo '{"number":5,"title":"t","body":"b"}' ;;
  *) echo '{"default_branch":"main"}' ;;
esac
S
chmod +x "$T/bin/claude" "$T/bin/gh"
export PATH="$T/bin:$PATH" HOME="$T/home" OPENROUTER_API_KEY=sk-or-test
git config --global url."$T/origin.git".insteadOf https://github.com/acme/app.git
git config --global user.name t; git config --global user.email t@example.com
git init -q --bare -b main "$T/origin.git"
git clone -q https://github.com/acme/app.git "$T/clone" 2> /dev/null
cd "$T/clone"
echo a > a.txt; git add a.txt; git commit -q -m base; git push -q origin HEAD:main

stopped_by() { # <name> <kill arguments, with PID for the process>
  rm -f "$T/started"
  "$FIXER" local https://github.com/acme/app/issues/5 > "$T/out" 2>&1 &
  local pid=$!
  for _ in $(seq 100); do [ ! -e "$T/started" ] || break; sleep 0.1; done
  [ -e "$T/started" ] || { cat "$T/out" >&2; fail "the agent did not start"; }
  sleep 1.5
  [ "$(pgrep -f "sleep $TAG" | wc -l)" -ge 3 ] || fail "expected the agent's processes to be running"
  # shellcheck disable=SC2086
  kill ${2//PID/$pid}
  local code=0; wait "$pid" || code=$?
  [ "$code" -ne 0 ] || fail "$1: a stopped run counts as success"
  sleep 0.5
  ! pgrep -f "sleep $TAG" > /dev/null || fail "$1: processes are still running: $(pgrep -fl "sleep $TAG")"
  [ -z "$(ls -A "$HOME/.cache/bloodyfixer/runs" 2> /dev/null)" ] || fail "$1: copies are left behind"
  [ -z "$(git for-each-ref 'refs/heads/bloodyfixer/**')" ] || fail "$1: a stopped run made a branch"
  echo "ok: $1 stops everything"
}
stopped_by "Ctrl+C" "-INT -- -PID"
stopped_by "kill" "-TERM PID"
