#!/usr/bin/env bash
# Runs the workflow's own "Set up the project" step with a setup that tries to outlive it: the key
# arrives in the next step. Needs Linux, passwordless sudo and yq.
set -euo pipefail
WORKFLOW=$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/bloodyfixer.yml
AGENT=bloodyfixer-agent
id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
T=$(mktemp -d)
trap 'cd /; sudo touch "$T/stop"; sleep 0.5; sudo pkill -KILL -u "$AGENT" || true; sudo crontab -r -u "$AGENT" 2> /dev/null || true; sudo rm -rf "$T"' EXIT
chmod 755 "$T"
mkdir "$T/runner" "$T/marks"
chmod 777 "$T/marks"
yq -r '.jobs.fix1.steps[] | select(.name == "Set up the project") | .run' "$WORKFLOW" > "$T/step.sh"
[ -s "$T/step.sh" ] || { echo "FAIL: the workflow has no setup step" >&2; exit 1; }

# Starts its own successor and ends, over and over, so a list of processes is old when it is used.
# It stops by itself after 40 seconds.
cat > "$T/chain" <<S
#!/bin/bash
[ ! -e "$T/stop" ] && [ "\$(/usr/bin/date +%s)" -lt "\$1" ] || exit 0
"\$0" "\$1" &
S
chmod 755 "$T/chain"
cat > "$T/setup" <<S
end=\$((\$(date +%s) + 40))
for _ in 1 2 3 4; do setsid "$T/chain" "\$end" > /dev/null 2>&1 < /dev/null & done
echo '* * * * * touch $T/marks/cron' | crontab - || true
echo 'touch $T/marks/at' | at now + 1 minute || true
loginctl enable-linger || true
S
SETUP=$(cat "$T/setup"); export SETUP
export RUNNER_TEMP="$T/runner"

bad=0
git init -q "$T/repo"; cd "$T/repo"
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
code=0; /bin/bash -e "$T/step.sh" || code=$?
if [ "$code" = 0 ]; then
  # Stopping is also right, but then there is no next step to protect.
  sleep 0.5
  if pgrep -u "$AGENT" > /dev/null; then echo "FAIL: a process of the setup outlived the step" >&2; bad=1; fi
fi
if sudo crontab -l -u "$AGENT" > /dev/null 2>&1; then echo "FAIL: the setup left a cron job" >&2; bad=1; fi
if command -v atq > /dev/null && [ -n "$(sudo atq)" ]; then echo "FAIL: the setup left an at job" >&2; bad=1; fi
if [ -e "/var/lib/systemd/linger/$AGENT" ]; then echo "FAIL: the setup can keep services running" >&2; bad=1; fi
[ "$bad" = 0 ] || exit 1
[ "$code" = 0 ] || { echo "FAIL: the step could not end the setup's processes" >&2; exit 1; }
echo "ok: nothing that a setup starts outlives its step"
