#!/bin/bash
# macOS IntelliJ IDEA 2026.3.1. Run only with a project you intend to open.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
ide="/Applications/IntelliJ IDEA.app/Contents"
if [[ $# -lt 1 || $# -gt 2 || ! -d "$1" ]]; then
  echo "Usage: $0 PROJECT_DIRECTORY [FILE]" >&2
  exit 2
fi
project=$(cd "$1" && pwd)
profile="${IDEA_LEAN_HOME:-$here/lab/lean-profile}"
mkdir -p "$profile"
profile=$(cd "$profile" && pwd)
if [[ ! -e "$profile/.nano-lean" ]]; then
  if [[ -n "$(ls -A "$profile")" ]]; then
    echo "Use an empty directory for the test profile" >&2
    exit 1
  fi
  touch "$profile/.nano-lean"
fi
mkdir -p "$profile/config/options"
export IDEA_PROPERTIES="$profile/paths"
for part in config system plugins log; do
  echo "idea.$part.path=$profile/$part"
done > "$IDEA_PROPERTIES"
if [[ ! -e "$profile/config/disabled_plugins.txt" ]]; then
  cp "$here/measurements/idea-lean/disabled_plugins.txt" "$profile/config/"
fi
unset IDEA_VM_OPTIONS
shift
exec "$ide/MacOS/idea" "$project" "$@"
