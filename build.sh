#!/bin/sh
# Build and install SIMH using the existing GNU make targets.
# --static selects the headless, self-contained link profile.
# Both modes compile through make, run its tests, and install as the
# invoking user. A protected destination must be prepared separately.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
cd "$root"

usage()
{
    echo "Usage: $0 [--static] [target ...]"
    echo "Environment: PDP10_PREFIX, TMPDIR, JOBS, CC, GCC, MAKE"
    echo "Static SDL: SDL2_CONFIG (existing headless static SDL), SDL_VERSION"
}

# Accept the previous STATIC=1 interface for existing callers.
case "${STATIC:-0}" in
    0|'') static=0 ;;
    1) static=1 ;;
    *) echo "Invalid STATIC; use 0 or 1" >&2; exit 2 ;;
esac
while [ "$#" -gt 0 ]; do
    case "$1" in
        --static) static=1; shift ;;
        --help|-h) usage; exit 0 ;;
        --) shift; break ;;
        -*) usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [ "$#" -eq 0 ]; then
    set -- pdp6 pdp10-ka pdp10-ki pdp10-kl pdp10-ks
    if [ "$static" -eq 0 ]; then
        set -- "$@" i701 i704 i7010 i7070 i7080 i7090
    fi
fi
# Only actual simulator targets are installable.
for target do
    case "$target" in
        pdp6|pdp10-ka|pdp10-ki|pdp10-kl|pdp10-ks|i701|i704|i7010|i7070|i7080|i7090|b5500|ibm360|icl1900|sel32) ;;
        *) echo "Unknown simulator target: $target" >&2; exit 2 ;;
    esac
done

: "${PDP10_PREFIX:=/usr/local}"
case "$PDP10_PREFIX" in /*) ;; *) PDP10_PREFIX="$PWD/$PDP10_PREFIX" ;; esac
: "${TMPDIR:=$HOME/tmp}"
export PDP10_PREFIX TMPDIR
mkdir -p "$TMPDIR"

JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)}
case "$JOBS" in ''|*[!0-9]*|0) echo "Invalid JOBS" >&2; exit 2;; esac

BUILD_MAKE=${MAKE:-}
if [ -z "$BUILD_MAKE" ]; then
    for candidate in gmake make; do
        if "$candidate" --version 2>/dev/null | grep -q 'GNU Make'; then
            BUILD_MAKE=$candidate
            break
        fi
    done
fi
if [ -z "$BUILD_MAKE" ] || ! "$BUILD_MAKE" --version 2>/dev/null | grep -q 'GNU Make'; then
    echo "GNU make is required." >&2
    exit 1
fi
BUILD_CC=${GCC:-${CC:-}}
if [ -z "$BUILD_CC" ]; then
    if [ "$(uname -s)" = OpenBSD ]; then
        BUILD_CC=egcc
    elif [ "$static" -eq 1 ] && command -v musl-gcc >/dev/null 2>&1; then
        BUILD_CC=musl-gcc
    else
        BUILD_CC=cc
    fi
fi
command -v "$BUILD_CC" >/dev/null 2>&1 || { echo "Compiler unavailable: $BUILD_CC" >&2; exit 1; }

run_logged()
{
    desc=$1
    log=$2
    shift 2
    if ! "$@" >"$log" 2>&1; then
        echo "  !! $desc failed; log follows:" >&2
        sed -n '1,220p' "$log" >&2
        exit 1
    fi
}

fetch()
{
    url=$1
    output=$2
    if command -v wget >/dev/null 2>&1; then
        wget -q -O "$output.part" "$url"
    elif command -v curl >/dev/null 2>&1; then
        curl -fL -o "$output.part" "$url"
    else
        echo "  !! wget or curl is required to fetch SDL2" >&2
        exit 1
    fi
    mv -f "$output.part" "$output"
}

# Keep output sets separate, and never install old binaries after failure.
if [ "$static" -eq 1 ]; then
    OUT=$root/sims
else
    OUT=$root/BIN
fi
mkdir -p "$OUT/buildtools"
probe=
stage=
trap 'test -z "$probe" || rm -rf "$probe"; test -z "$stage" || rm -f "$stage"' EXIT
trap 'exit 1' HUP INT TERM
STATIC_LINK_FLAGS=
SECTION_FLAGS=
SDL_CONFIG=${SDL2_CONFIG:-}
if [ "$static" -eq 1 ]; then
    probe=$(mktemp -d "$TMPDIR/sims-link.XXXXXXXX")
    printf '%s\n' 'int main(void) { return 0; }' >"$probe/main.c"
    "$BUILD_CC" "$probe/main.c" -static -o "$probe/main"
    (ulimit -c 0; "$probe/main")
    STATIC_LINK_FLAGS=-static
    # Linker acceptance alone is insufficient on old native linkers:
    # each optional flag must also preserve a runnable executable.
    for flag in -no-pie -ffunction-sections -fdata-sections -Wl,--gc-sections; do
        if "$BUILD_CC" "$probe/main.c" $SECTION_FLAGS $STATIC_LINK_FLAGS "$flag" \
                -o "$probe/main" >"$probe/flags.log" 2>&1 &&
           (ulimit -c 0; "$probe/main") >>"$probe/flags.log" 2>&1; then
            case "$flag" in
                -ffunction-sections|-fdata-sections) SECTION_FLAGS="$SECTION_FLAGS $flag" ;;
                *) STATIC_LINK_FLAGS="$STATIC_LINK_FLAGS $flag" ;;
            esac
        fi
    done
    "$BUILD_CC" "$probe/main.c" $SECTION_FLAGS $STATIC_LINK_FLAGS -o "$probe/main"
    (ulimit -c 0; "$probe/main")
    DEPS=$root/.static-deps
    SDL_VERSION=${SDL_VERSION:-2.30.9}
    # --- 1. Build (once) a self-contained, headless static libSDL2.a ------------
    #
    # The same minimal SDL2 is built from source on every host so the result
    # does not depend on whatever the distro's SDL2 package enabled.  An
    # existing headless build can be reused via SDL2_CONFIG or $DEPS.
    if [ -n "${SDL2_CONFIG:-}" ]; then
        command -v "$SDL2_CONFIG" >/dev/null 2>&1 || exit 1
        SDL_CONFIG=$SDL2_CONFIG
    elif [ -x "$DEPS/bin/sdl2-config" ] &&
         [ "$(cat "$DEPS/.compiler" 2>/dev/null)" = "$BUILD_CC" ] &&
         [ "$(cat "$DEPS/.source-root" 2>/dev/null)" = "$root" ] &&
         [ "$(cat "$DEPS/.profile" 2>/dev/null)" = headless ] &&
         [ "$(cat "$DEPS/.release" 2>/dev/null)" = "$SDL_VERSION" ]; then
        SDL_CONFIG=$DEPS/bin/sdl2-config
    else
        echo ">> Building headless static SDL2 $SDL_VERSION into $DEPS"
        mkdir -p "$DEPS/src"
        cd "$DEPS/src"
        tarball="SDL2-$SDL_VERSION.tar.gz"
        [ -f "$tarball" ] || fetch "https://libsdl.org/release/$tarball" "$tarball"
        # Extract unless a complete tree (with configure) is already present.
        [ -f "SDL2-$SDL_VERSION/configure" ] || { rm -rf "SDL2-$SDL_VERSION"; tar xzf "$tarball"; }
        cd "SDL2-$SDL_VERSION"
        # Keep the log outside the source tree: SDL's generated makefiles may
        # remove *.log files there during the build.
        SDL_BUILD_LOG="$DEPS/SDL2-$SDL_VERSION.build.log"
        # Generated dependency files contain absolute paths.  Clear them before
        # reconfiguration so a relocated checkout or prefix rebuilds cleanly.
        if [ -f Makefile ]; then
            run_logged "SDL2 clean" "$SDL_BUILD_LOG" "$BUILD_MAKE" clean
        fi
        # Keep the full SDL API (so sim_video.c links) but drop every backend
        # that would introduce an external shared-library dependency.  The
        # dummy video/audio drivers remain and are all we need headless.
        run_logged "SDL2 configure" "$SDL_BUILD_LOG" \
            env CC="$BUILD_CC" ./configure --prefix="$DEPS" --disable-shared --enable-static \
            --without-x --disable-loadso \
            --disable-video-x11 --disable-video-wayland --disable-video-kmsdrm \
            --disable-video-vulkan \
            --disable-video-opengl --disable-video-opengles --disable-video-opengles2 \
            --disable-alsa --disable-pulseaudio --disable-jack --disable-pipewire \
            --disable-sndio --disable-esd --disable-arts --disable-nas \
            --disable-libudev --disable-dbus --disable-ibus --disable-fcitx
        run_logged "SDL2 build" "$SDL_BUILD_LOG" \
            "$BUILD_MAKE" -j"$JOBS"
        run_logged "SDL2 install" "$SDL_BUILD_LOG" "$BUILD_MAKE" install
        printf '%s\n' "$BUILD_CC" >"$DEPS/.compiler"
        printf '%s\n' "$root" >"$DEPS/.source-root"
        printf '%s\n' headless >"$DEPS/.profile"
        printf '%s\n' "$SDL_VERSION" >"$DEPS/.release"
        cd "$root"
        SDL_CONFIG=$DEPS/bin/sdl2-config
    fi
    echo ">> Using SDL2: $SDL_CONFIG"
    echo ">> Using compiler: $BUILD_CC"
    echo ">> Using GNU make: $BUILD_MAKE"
    echo ">> Using static-link flags:$STATIC_LINK_FLAGS"


    printf '%s\n' '#include <SDL.h>' 'int main(void) { SDL_Quit(); return 0; }' >"$probe/sdl.c"
    # sdl2-config emits compiler/linker arguments, not shell code.
    "$BUILD_CC" $STATIC_LINK_FLAGS $("$SDL_CONFIG" --cflags) "$probe/sdl.c" \
        $("$SDL_CONFIG" --static-libs) -o "$probe/sdl"
    (ulimit -c 0; "$probe/sdl")
fi

# On the supported hosts, gmv/mv -T makes publication atomic even when
# an old destination is a symlink. Do not follow or modify its target.
MOVE=mv
if [ "$(uname -s)" = OpenBSD ]; then MOVE=gmv; fi

echo "Building $* with $BUILD_CC (static=$static)"
# The ordinary target recipes also execute the built-in diagnostics.
"$BUILD_MAKE" -B -j"$JOBS" GCC="$BUILD_CC" BIN="$OUT/" \
    SIM_STATIC="$static" STATIC_COMPILE_FLAGS="$SECTION_FLAGS" \
    STATIC_LINK_FLAGS="$STATIC_LINK_FLAGS" \
    ${SDL_CONFIG:+SDLX_CONFIG="$SDL_CONFIG"} "$@"

for target do
    test -x "$OUT/$target"
done
mkdir -p "$PDP10_PREFIX/bin"
for target do
    stage=$(mktemp "$PDP10_PREFIX/bin/.$target.XXXXXXXX")
    install -m 755 "$OUT/$target" "$stage"
    "$MOVE" -fT -- "$stage" "$PDP10_PREFIX/bin/$target"
    stage=
    echo "Installed $PDP10_PREFIX/bin/$target"
done
