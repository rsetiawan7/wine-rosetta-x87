#!/usr/bin/env bash
# Install Wine 11.6 staging + the Rosetta x87 JIT + DXVK/MoltenVK on Apple Silicon,
# and register it as a Steam compatibility tool.
#
# Idempotent: safe to re-run. Downloads are cached and checksum-verified.
#
#   ./install.sh                 # install, register with Steam if Steam is present
#   ./install.sh --no-steam      # install only, no Steam integration
#   ./install.sh --install-dir ~/Applications/Wine-RosettaX87
#   ./install.sh --cache-dir ~/Downloads/wine-cache   # reuse already-downloaded archives
#
# Everything lands in $INSTALL_DIR. Nothing outside it is modified except the Steam
# compatibility tool directory and (optionally) a desktop shortcut.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

INSTALL_DIR="${WINEX87_INSTALL_DIR:-$HOME/Applications/Wine-RosettaX87}"
CACHE_DIR="${WINEX87_CACHE_DIR:-$HOME/Library/Caches/wine-rosetta-x87}"
STEAM_COMPAT_DIR="$HOME/Library/Application Support/Steam/compatibilitytools.d"
TOOL_NAME="wine-rosetta-x87-11.6"
DESKTOP_SIZE="${WINEX87_DESKTOP:-1680x1050}"

# Pinned upstream artifacts. The wine build is the whole point: 11.6 staging from
# aitorciki/macOS_Wine_builds is the last build whose ntdll.so honours ROSETTA_X87_PATH.
WINE_URL="https://github.com/aitorciki/macOS_Wine_builds/releases/download/11.6/wine-staging-11.6-osx64.tar.xz"
WINE_SHA="054113ce6d9322ccb2444df2a89abad3c7a8fee12b836ae0f400e00e6398eb70"
WINE_FILE="wine-staging-11.6-osx64.tar.xz"

RX87_URL="https://github.com/Lifeisawful/rosettax87_jit/releases/download/latest/rosettax87-jit-macos-arm64.tar.gz"
RX87_SHA="81a4828d71ea8968787ac025c7029b15897961469521b6c591fee0b6bd485e21"
RX87_FILE="rosettax87-jit-macos-arm64.tar.gz"

D9VK_URL="https://github.com/Sikarugir-App/d9vk/releases/download/v1.10.3-20250511/d9vk-macOS-async-v1.10.3-20250511.tar.gz"
D9VK_SHA="13a088e96c90501705c26326044ccc57e2b03adda3ed0dd7061e89249d4c176e"
D9VK_FILE="d9vk-macOS-async-v1.10.3-20250511.tar.gz"

INSTALL_STEAM=auto

usage() {
    sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --install-dir) INSTALL_DIR="$2"; shift 2 ;;
        --cache-dir)   CACHE_DIR="$2"; shift 2 ;;
        --steam)       INSTALL_STEAM=yes; shift ;;
        --no-steam)    INSTALL_STEAM=no; shift ;;
        -h|--help)     usage; exit 0 ;;
        *) echo "install.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

say()  { printf '%s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

# --- preflight --------------------------------------------------------------------------
step "Preflight"

[ "$(uname -s)" = Darwin ] || die "macOS only (found $(uname -s))"
[ "$(uname -m)" = arm64 ] || die "Apple Silicon only: the x87 JIT hooks Rosetta, which exists only on arm64"

for tool in curl tar shasum xz; do
    command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"
done

# Rosetta 2 must be installed: this wine tree is x86_64.
if ! arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
    die "Rosetta 2 is not installed. Install it with: softwareupdate --install-rosetta --agree-to-license"
fi
say "macOS $(sw_vers -productVersion) on $(uname -m), Rosetta present"

if [ "$INSTALL_STEAM" = auto ]; then
    if [ -d "$(dirname "$STEAM_COMPAT_DIR")" ]; then INSTALL_STEAM=yes; else INSTALL_STEAM=no; fi
fi

mkdir -p "$INSTALL_DIR" "$CACHE_DIR"

# --- fetch ------------------------------------------------------------------------------
sha256() { shasum -a 256 "$1" | awk '{print $1}'; }

fetch() {
    url="$1"; want="$2"; file="$3"
    dest="$CACHE_DIR/$file"
    if [ -f "$dest" ] && [ "$(sha256 "$dest")" = "$want" ]; then
        say "cached   $file"
        return 0
    fi
    say "download $file"
    curl -fL --retry 3 --retry-delay 2 -# -o "$dest.part" "$url"
    got="$(sha256 "$dest.part")"
    if [ "$got" != "$want" ]; then
        rm -f "$dest.part"
        die "checksum mismatch for $file
  expected $want
  got      $got
Refusing to install an unverified archive."
    fi
    mv -f "$dest.part" "$dest"
    say "verified $file"
}

step "Downloading components (about 300 MB on a cold cache)"
fetch "$WINE_URL" "$WINE_SHA" "$WINE_FILE"
fetch "$RX87_URL" "$RX87_SHA" "$RX87_FILE"
fetch "$D9VK_URL" "$D9VK_SHA" "$D9VK_FILE"

# --- wine -------------------------------------------------------------------------------
step "Installing Wine 11.6 staging into $INSTALL_DIR"
if [ -d "$INSTALL_DIR/Wine Staging.app" ]; then
    say "already extracted, keeping the existing tree"
else
    tar -xJf "$CACHE_DIR/$WINE_FILE" -C "$INSTALL_DIR"
fi
WINE="$INSTALL_DIR/Wine Staging.app/Contents/Resources/wine/bin/wine"
WINEBOOT="$INSTALL_DIR/Wine Staging.app/Contents/Resources/wine/bin/wineboot"
[ -x "$WINE" ] || die "wine did not extract as expected: $WINE"
say "$("$WINE" --version)"

# MoltenVK is bundled with this build; DXVK has nothing to talk to without it.
[ -f "$INSTALL_DIR/Wine Staging.app/Contents/Resources/wine/lib/libMoltenVK.dylib" ] \
    || die "this wine build has no libMoltenVK.dylib; DXVK cannot work without it"
say "MoltenVK present (bundled)"

# --- x87 JIT ----------------------------------------------------------------------------
step "Installing the Rosetta x87 JIT"
mkdir -p "$INSTALL_DIR/rx87"
tar -xzf "$CACHE_DIR/$RX87_FILE" -C "$INSTALL_DIR/rx87" --strip-components=1
LOADER="$INSTALL_DIR/rx87/runtime_loader"
[ -x "$LOADER" ] || die "runtime_loader missing after extraction"
say "runtime_loader installed"

# --- DXVK -------------------------------------------------------------------------------
step "Installing DXVK (d3d9 -> Vulkan -> Metal)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$CACHE_DIR/$D9VK_FILE" -C "$tmp"
mkdir -p "$INSTALL_DIR/dxvk/x32" "$INSTALL_DIR/dxvk/x64"
x32="$(find "$tmp" -path '*/x32/d3d9.dll' -type f | head -1)"
x64="$(find "$tmp" -path '*/x64/d3d9.dll' -type f | head -1)"
[ -n "$x32" ] && [ -n "$x64" ] || die "d9vk archive layout not recognised"
cp -p "$x32" "$INSTALL_DIR/dxvk/x32/d3d9.dll"
cp -p "$x64" "$INSTALL_DIR/dxvk/x64/d3d9.dll"
say "d3d9.dll staged for 32-bit and 64-bit"

# --- launcher ---------------------------------------------------------------------------
step "Installing the command-line launcher"
cp -p "$REPO_ROOT/bin/winex87" "$INSTALL_DIR/winex87"
chmod 755 "$INSTALL_DIR/winex87"
say "$INSTALL_DIR/winex87"

# --- shared prefix ----------------------------------------------------------------------
step "Creating the shared prefix (first run takes about a minute)"
export WINEPREFIX="$INSTALL_DIR/prefix"
if [ -f "$WINEPREFIX/system.reg" ]; then
    say "prefix already initialised"
else
    "$WINEBOOT" -i >/dev/null 2>&1 || die "wineboot failed"
fi

# --- Steam tool -------------------------------------------------------------------------
if [ "$INSTALL_STEAM" = yes ]; then
    step "Registering the Steam compatibility tool"
    TOOL_DIR="$STEAM_COMPAT_DIR/$TOOL_NAME"
    mkdir -p "$TOOL_DIR"
    cp -R "$REPO_ROOT/steam/winex87/." "$TOOL_DIR/"
    # Bake the install path into the run script.
    escaped="$(printf '%s' "$INSTALL_DIR" | sed -e 's/[&|\\]/\\&/g')"
    sed -i '' "s|@WINEX87_HOME@|$escaped|g" "$TOOL_DIR/run"
    chmod 755 "$TOOL_DIR/run"
    # A signature is not required, but a stale one can make Steam refuse to exec.
    codesign --force --sign - "$TOOL_DIR/run" >/dev/null 2>&1 || true
    say "installed: $TOOL_DIR"
    say "display name: Wine 11.6 + Rosetta x87 (DXVK/Metal)"
else
    say ""
    say "Skipped Steam integration (--no-steam)."
fi

# --- prepare the shared prefix ----------------------------------------------------------
step "Preparing the shared prefix (DXVK staging + virtual desktop)"
if [ "$INSTALL_STEAM" = yes ]; then
    # STEAM_COMPAT_DATA_PATH must be cleared: if the caller's shell happens to have it set,
    # the run script would prefer it over WINEPREFIX and prepare the wrong prefix.
    WINEPREFIX="$WINEPREFIX" STEAM_COMPAT_DATA_PATH= WINEX87_DESKTOP="$DESKTOP_SIZE" \
        "$STEAM_COMPAT_DIR/$TOOL_NAME/run" setup || die "prefix setup failed"
else
    # No tool installed, so stage by hand.
    for pair in syswow64:x32 system32:x64; do
        d="$WINEPREFIX/drive_c/windows/${pair%%:*}"
        s="$INSTALL_DIR/dxvk/${pair##*:}/d3d9.dll"
        if [ -d "$d" ] && [ -f "$s" ]; then
            [ -f "$d/d3d9.dll.winebackup" ] || cp -p "$d/d3d9.dll" "$d/d3d9.dll.winebackup" 2>/dev/null || true
            cp -p "$s" "$d/d3d9.dll"
        fi
    done
    "$WINE" reg add 'HKCU\Software\Wine\Explorer' /v Desktop /t REG_SZ /d Default /f >/dev/null 2>&1 || true
    "$WINE" reg add 'HKCU\Software\Wine\Explorer\Desktops' /v Default /t REG_SZ /d "$DESKTOP_SIZE" /f >/dev/null 2>&1 || true
fi

# --- done -------------------------------------------------------------------------------
cat <<EOF

==> Installed

  Wine          $WINE
  x87 JIT       $LOADER
  DXVK          $INSTALL_DIR/dxvk/{x32,x64}/d3d9.dll
  Launcher      $INSTALL_DIR/winex87
  Shared prefix $WINEPREFIX
EOF

if [ "$INSTALL_STEAM" = yes ]; then
cat <<EOF
  Steam tool    $STEAM_COMPAT_DIR/$TOOL_NAME

  Next: quit and reopen Steam, then
    Settings -> Compatibility -> Default compatibility tool
    -> "Wine 11.6 + Rosetta x87 (DXVK/Metal)"

  For a single game instead: right-click it -> Properties -> Compatibility.
EOF
fi

cat <<EOF

  Without Steam:
    $INSTALL_DIR/winex87 "C:\\path\\to\\game.exe"

  Verify the x87 JIT is live: a game's window title or the Metal HUD should show a real
  frame rate. If the window opens black at 30 FPS, click once inside it: wine does not
  present until input reaches the client area.

  Troubleshooting: docs/TROUBLESHOOTING.md
EOF
