#!/usr/bin/env bash
# Materialise the Logos Execution Zone tree these crates build against, at a PINNED commit with
# the patch series in patches/ applied, into ./.lez-build.
#
# Why this exists: every crate here has path dependencies on the engine (lee_core, token_core,
# the wallet crate, ...). Those types decide the on-chain encodings, so the guest must be built
# against the SAME engine generation the zone runs, or its ImageID is for a program that reads
# accounts differently. Pinning the commit is what makes the guest binary reproducible; letting
# cargo resolve a moving branch would not be.
#
# The patch series adds the encrypted-storage wallet API the client uses (open_encrypted, the
# stdin password convention, the statistics path). It is applied with `git am` onto the pinned
# base, on a branch called medusa-build.
#
# Usage:
#   ./setup-engine.sh                 # clone + checkout + patch into ./.lez-build
#   LEZ_SRC=~/my-checkout ./setup-engine.sh   # reuse an existing checkout instead of cloning
#
# Overrides (all optional): LEZ_REPO, LEZ_BASE_REV, LEZ_PATCH_DIR, LEZ_SRC.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${LEZ_SRC:-$HERE/.lez-build}"
REPO="${LEZ_REPO:-https://github.com/logos-blockchain/logos-execution-zone.git}"

# Upstream tag v0.2.4, which rebuilt no guest program and is therefore the v0.2.2 program
# generation: the generation the deployed faucet was built against and the public zones run.
BASE_REV="${LEZ_BASE_REV:-47eba256479f6f785acbd138834340703cd03401}"
PATCH_DIR="${LEZ_PATCH_DIR:-$HERE/patches}"

echo ">> engine source:  $SRC"
echo ">> pinned base:    $BASE_REV"
echo ">> patch series:   $PATCH_DIR"

if [ ! -d "$SRC/.git" ]; then
    echo ">> cloning $REPO"
    git clone "$REPO" "$SRC"
fi

cd "$SRC"
git fetch --all --tags
# No --force: a fetch that would MOVE an existing tag is refused rather than silently adopted.
git am --abort 2>/dev/null || true
git checkout -f -B medusa-build "$BASE_REV"

# HARD GATE. `git am` succeeding proves nothing about the base: patches apply by context, so a
# series can land cleanly on the wrong commit and produce a different program. Assert the base
# is exactly what we pinned.
got="$(git rev-parse HEAD)"
if [ "$got" != "$BASE_REV" ]; then
    echo "!! base commit mismatch: expected $BASE_REV, got $got" >&2
    exit 1
fi

count="$(ls -1 "$PATCH_DIR"/*.patch 2>/dev/null | wc -l)"
[ "$count" -gt 0 ] || { echo "!! no patches found in $PATCH_DIR" >&2; exit 1; }
echo ">> applying $count patch(es) onto $BASE_REV"
# git am needs a committer identity, and a CI runner has none configured.
git -c user.name="medusa-faucet build" -c user.email="build@localhost" am "$PATCH_DIR"/*.patch

echo
echo "engine ready at $SRC (branch medusa-build, base $BASE_REV + $count patch(es))"
echo "next:"
echo "  cargo test  --manifest-path shared/Cargo.toml     # pure, no chain"
echo "  cargo build --release --manifest-path client/Cargo.toml"
