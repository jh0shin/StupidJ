#!/bin/bash
# macOS, dedicated Tolgee experiment only. Uses existing local tool downloads.
set -eu
cd "$(dirname "$0")/lab"
export JAVA_HOME="$PWD/java" GRADLE_USER_HOME="$PWD/gradle"
export PATH="$PWD/docker:$JAVA_HOME/bin:$PATH"
test -x "$JAVA_HOME/bin/java"
test -x "$PWD/docker/docker"
test "$(git -C analysis rev-parse HEAD)" = 0fcebb9dec4bd82aabe48601dcb076910625a2c7
test "$(git -C alt rev-parse HEAD)" = 4796ef790b5e8077870c39614e9706d1d57c448e
test -z "$(git -C alt status --porcelain)"
test -z "$(git -C analysis status --porcelain)"
mkdir .probe-lock
trap 'rmdir .probe-lock' EXIT
python3 ../probe.py >probe.log 2>&1 &
pid=$!
while kill -0 "$pid" 2>/dev/null; do
  ps -Ao pid,ppid,rss,%cpu,comm | awk -v t="$(date +%s)" -v folder="$PWD/" 'index($0,folder) && /\/bin\/(java|intellij-server)$/ {print t,$1,$2,$3,$4}'
  sleep 1
done > allrss.log
wait "$pid"
cat probe.log
