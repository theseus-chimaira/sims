#!/bin/sh
# Build the host component and install into the selected PDP-10 prefix.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
: "${PDP10_PREFIX:?set PDP10_PREFIX}"
case "$PDP10_PREFIX" in /*) ;; *) PDP10_PREFIX="$PWD/$PDP10_PREFIX" ;; esac
export PDP10_PREFIX
: "${TMPDIR:=$HOME/tmp}"
export TMPDIR
mkdir -p "$TMPDIR"
. "$root/install-priv-v1.sh"
: "${JOBS:=2}"
case "$JOBS" in ''|*[!0-9]*|0) echo "invalid JOBS" >&2; exit 2;; esac

# Keep the deployed PDP-6/PDP-10 and IBM 7000 configurations.
cd "$root"
set -- pdp6 pdp10-ka pdp10-ki pdp10-kl pdp10-ks i701 i704 i7010 i7070 i7080 i7090
make -j"$JOBS" GCC="${CC:-cc}" "$@"
for name do p10_install_bin "BIN/$name" "$name"; done
