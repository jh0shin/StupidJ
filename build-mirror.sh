#!/bin/bash
set -eu
cd "$(dirname "$0")"
compiler=$(command -v rustc || true)
if [[ -z "$compiler" && -x research/lab/rust/cargo/bin/rustc ]]; then
    export RUSTUP_HOME="$PWD/research/lab/rust/rustup"
    compiler="$PWD/research/lab/rust/cargo/bin/rustc"
fi
if [[ -z "$compiler" ]]; then
    echo "Rust unavailable. Using Python mirror." >&2
    rm -f .build/nano-mirror
    exit 0
fi
mkdir -p .build
"$compiler" --edition 2021 -O Sources/mirror.rs -o .build/nano-mirror
