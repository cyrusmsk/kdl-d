#!/bin/zsh
# Run the official `kdl-test` suite (other_implementations/kdl-test-source)
# against the kdl-d decoder.
#
# Usage: test/run_kdl_test.sh [--build]
#
# Requires: cargo (Rust 1.85+ for the edition-2024 kdl-test source), dub + ldc2.

set -e
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
KDL_TEST_SRC="$ROOT/other_implementations/kdl-test-source"

if [[ ! -d "$KDL_TEST_SRC" ]]; then
    echo "error: $KDL_TEST_SRC not found" >&2
    exit 1
fi

if [[ "$1" == "--build" || ! -x "$KDL_TEST_SRC/target/release/kdl-test" ]]; then
    (cd "$KDL_TEST_SRC" && cargo +1.95 build --release)
fi

(cd "$ROOT/kdl-decoder" && dub build --quiet)

exec "$KDL_TEST_SRC/target/release/kdl-test" run --decoder "$ROOT/kdl-decoder/kdl-decoder"
