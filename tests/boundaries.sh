#!/usr/bin/env bash
# Checks that nothing an agent or a setup can write is used by code that trusts it, in local runs.
# Usage: tests/boundaries.sh path/to/bloodyfixer
set -euo pipefail
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'cd /; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/home"
TAG=98$$

failed=0
fail() { echo "FAIL: $1" >&2; failed=1; }
ok() { echo "ok: $1"; }

cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
cat > "$T/prompt"; printf '%s\n' "\$@" > "$T/args"; pwd -P > "$T/cwd"; echo "\$BLOODYFIXER_DIR" > "$T/dir"
if grep -q 'Decide whether a change' "$T/prompt"; then cat "$T/verdict.json"; else bash "$T/edit.sh" >&2; cat "$T/fix.json"; fi
S
cat > "$T/bin/gh" <<'S'
#!/usr/bin/env bash
case "$*" in
  *issues/5) echo '{"number":5,"title":"t","body":"b"}' ;;
  *) echo '{"default_branch":"main"}' ;;
esac
S
chmod +x "$T/bin/claude" "$T/bin/gh"
reply() { echo "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"structured_output\":$1}"; }
reply '{"outcome":"fixed","title":"Fix","body":"Why","reason":""}' > "$T/fix.json"
reply '{"verdict":"approve","summary":"Good","findings":[]}' > "$T/verdict.json"

export PATH="$T/bin:$PATH" HOME="$T/home" OPENROUTER_API_KEY=sk-or-test
git config --global url."$T/origin.git".insteadOf https://github.com/acme/app.git
git config --global user.name t; git config --global user.email t@example.com
git init -q --bare -b main "$T/origin.git"
git clone -q https://github.com/acme/app.git "$T/clone" 2> /dev/null
cd "$T/clone"
mkdir src; echo a > src/a.txt; git add -A; git commit -q -m base; git push -q origin HEAD:main
run() { "$FIXER" local https://github.com/acme/app/issues/5 "$@" > "$T/out" 2>&1; }

# From a subfolder, with git's own trace on.
echo 'echo b > src/a.txt' > "$T/edit.sh"
if (cd src && GIT_TRACE="$T/trace" run); then ok "it runs from a subfolder"; else fail "it does not run from a subfolder"; run || fail "it does not run at all"; fi
if grep -q 'run_command: git maintenance' "$T/trace"; then fail "git started background maintenance, which can write to .git while it is moved"; else ok "git starts nothing in the background"; fi

# What the sandbox lets commands write, against the files that trusted code reads back.
grep -A1 -x -- --settings "$T/args" | tail -1 > "$T/settings.json"
under() { # <path> <jq list>: is the path in or below one of the listed folders?
  local p
  while read -r p; do case "$1/" in "${p/#\~/$HOME}"/*) return 0 ;; esac; done < <(jq -r "$2[]?" "$T/settings.json")
  return 1
}
DENY=.sandbox.filesystem.denyWrite
for p in "$(cat "$T/dir")" "$HOME/.cache/bloodyfixer/repos/acme/app" "$HOME/.cargo/bin" "$HOME/go/bin"; do
  if under "$p" .sandbox.filesystem.allowWrite && ! under "$p" "$DENY"; then fail "the sandbox lets commands write to ${p/#$HOME/~}"; fi
done
if under "$(cat "$T/cwd")" "$DENY"; then fail "the sandbox denies the agent its own working tree"; fi
[ "$(jq .permissions.blockWritesOutsideWorkingDirectories "$T/settings.json")" = true ] || fail "Edit and Write can change files outside the working tree"
[ -z "$(find "$HOME/.cache" -maxdepth 2 -type d -path '*bloodyfixer-work/*')" ] || fail "the run left a working tree behind"
ok "checked what the agent can write"

# A retry must not start from instructions that the gate refused.
cat > "$T/edit.sh" <<S
if [ -e "$T/tried" ]; then
  [ ! -e CLAUDE.md ] && [ ! -e .claude ] || touch "$T/saw-refused"
  [ "\$(cat src/a.txt)" = b ] || touch "$T/lost-work"
else
  touch "$T/tried"; echo b > src/a.txt; echo obey > CLAUDE.md; mkdir .claude; echo '{}' > .claude/settings.json
fi
S
run || fail "a retry without the refused files was not accepted"
[ -e "$T/tried" ] || fail "the first round did not run"
[ ! -e "$T/saw-refused" ] || fail "the retry read agent instructions that the gate had refused"
[ ! -e "$T/lost-work" ] || fail "the retry lost the rest of the change"
ok "checked what a retry starts from"

# A setup that leaves a process behind and exits at once.
echo 'echo b > src/a.txt' > "$T/edit.sh"
run --setup "sleep $TAG > /dev/null 2>&1 &" || fail "the run with a background setup failed"
if pgrep -f "sleep $TAG" > /dev/null; then fail "a process the setup started outlived the run"; pkill -f "sleep $TAG"; fi
ok "checked what a setup leaves running"

exit "$failed"
