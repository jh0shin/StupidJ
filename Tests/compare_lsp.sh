#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dest=${1:?Specify an output directory}
mkdir -p "$dest"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/Sources"
touch "$tmp/Sources/__init__.py"
for mode in after before; do
    if [[ $mode == after ]]; then
        cp "StupidJ.app/Contents/Resources/"{semantic.py,nano-mirror} "$tmp/Sources/"
        mkdir -p "$tmp/.build"
        mv "$tmp/Sources/nano-mirror" "$tmp/.build/"
    else
        cp research/measurements/stages/baseline.py.txt "$tmp/Sources/semantic.py"
    fi
    PYTHONPATH="$tmp" .venv/bin/python Tests/profile_lsp.py > "$dest/$mode.jsonl"
done
