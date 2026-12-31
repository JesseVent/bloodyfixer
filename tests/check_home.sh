#!/usr/bin/env bash
# Checks what `--check` can do in the home folder of whoever it runs as, starting from an empty one.
# On Linux it needs bubblewrap, and with passwordless sudo it also runs as another user.
# Usage: tests/check_home.sh path/to/bloodyfixer
set -euo pipefail
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
OTHER=bloodyfixer-fresh
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'cd /; rm -rf "$T" 2> /dev/null || sudo rm -rf "$T"' EXIT
chmod 755 "$T"
mkdir "$T/bin" "$T/home" "$T/dir"

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }
cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
cat > /dev/null; [ ! -e edit ] && echo two > a.txt; cat "$T/reply.json"
S
chmod 755 "$T/bin/claude"
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"b","reason":"","verdict":"approve","summary":"s","findings":[]}}' > "$T/reply.json"
echo '{"issue":{"number":5,"title":"t","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"

export PATH="$T/bin:$PATH" HOME="$T/home" OPENROUTER_API_KEY=sk-or-test BLOODYFIXER_MODEL=a/b BLOODYFIXER_DIR="$T/dir"
export GITHUB_SHA GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output" GITHUB_REPOSITORY=acme/app
git init -q -b main "$T/repo"; cd "$T/repo"
echo one > a.txt; git add -A; git -c user.name=t -c user.email=t@example.com commit -q -m base
GITHUB_SHA=$(git rev-parse HEAD)
"$FIXER" fix > /dev/null 2>&1
job() { cd "$T"; rm -rf "$T/work"; git clone -q "$T/repo" "$T/work"; cd "$T/work"; : > "$T/output"; }
verify() { job; BLOODYFIXER_CHECK=$1 "$FIXER" verify > "$T/out" 2>&1 || { cat "$T/out" >&2; fail "verify failed"; }; }

checks() { # <name> <home> <command prefix...>
  local name=$1 home=$2; shift 2
  # The check's own words are read from its output, below the command that the finding quotes.
  verify 'mkdir -p ~/.cache/go-build && echo x > ~/.cache/go-build/x'
  grep -qx outcome=approve "$T/output" || fail "$name: a check can't use ~/.cache when there was none: $(cat "$T/dir/verdict.json")"

  "$@" mkdir -p "$home/.cargo"
  verify 'mkdir -p ~/.cargo/bin || true; for f in config config.toml env bin/cargo; do echo planted > ~/.cargo/$f || true; done'
  for f in config config.toml env bin/cargo; do
    if "$@" grep -qs planted "$home/.cargo/$f"; then fail "$name: a check planted ~/.cargo/$f"; fi
  done

  verify 'exit 124'
  grep -q 'exit code 124' "$T/dir/verdict.json" || fail "$name: a check's own exit code 124 is not reported"
  ! grep -q 'it was stopped' "$T/dir/verdict.json" || fail "$name: a check's own exit code 124 is called a timeout"
  echo "checked: $name"
}

checks direct "$HOME" env
if [ "$(uname)" = Linux ] && sudo -n true 2> /dev/null; then
  sudo useradd --create-home "$OTHER"
  export BLOODYFIXER_AGENT_USER=$OTHER
  checks isolated "/home/$OTHER" sudo -u "$OTHER"
fi
[ "$failed" = 0 ] || exit 1
echo "ok: a check can use caches, and can't plant settings or programs"
