#!/bin/sh
# Optional isolated probe: Lean 4.35.0 + the repository's Zig 0.16.
set -eu
cd "$(dirname "$0")"
lean_bin=${LEAN_BIN:-lean}
zig_bin=${ZIG_BIN:-zig}
case "$("$lean_bin" --version)" in
  *"version 4.35.0,"*) ;;
  *) echo 'This probe requires Lean 4.35.0 (see lean-toolchain).' >&2; exit 1 ;;
esac
mkdir -p .build
export LEAN_PATH="$PWD/.build${LEAN_PATH:+:$LEAN_PATH}"
for module in BorrowModel Cleanup Probe Scope Bridge; do
  "$lean_bin" -DwarningAsError=true -o ".build/$module.olean" "$module.lean"
done
"$lean_bin" -DwarningAsError=true Audit.lean
"$lean_bin" -DwarningAsError=true --run Emit.lean > .build/generated.zig

reject() {
  case_name=$1
  expected=$2
  if "$lean_bin" -DwarningAsError=true --run Emit.lean "$case_name" > .build/rejected.out 2>&1; then
    echo "FAIL: $case_name unexpectedly emitted code" >&2
    exit 1
  fi
  if ! grep -F "$expected" .build/rejected.out > /dev/null; then
    cat .build/rejected.out >&2
    exit 1
  fi
  echo "[lean-borrows/$case_name] rejected as expected"
}
reject overlap 'overlapping or invalid mutable views'
reject escape 'borrow escapes its lease'
reject nested-escape 'borrow escapes its lease'
reject bad-index 'out-of-bounds access or non-byte write'

"$zig_bin" test --cache-dir .build/zig-cache --global-cache-dir .build/zig-global-cache \
  --dep native --dep jpp -Mroot=.build/generated.zig \
  --dep jpp -Mnative=Native.zig -Mjpp=../../src/jpp.zig
echo '[lean-borrows] PASS: proofs, rejection cases, and emitted native cleanup'
