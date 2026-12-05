#!/usr/bin/env bash
# Remove Wine-RosettaX87 and its Steam compatibility tool.
#
# Prefixes created per game under Steam's compatdata are NOT touched: they can be large and
# may hold saves. Remove one deliberately with:
#
#   rm -rf "$HOME/Library/Application Support/Steam/steamapps/compatdata/<appid>"
set -euo pipefail

INSTALL_DIR="${WINEX87_INSTALL_DIR:-$HOME/Applications/Wine-RosettaX87}"
TOOL_NAME="wine-rosetta-x87-11.6"
STEAM_TOOL_DIR="$HOME/Library/Application Support/Steam/compatibilitytools.d/$TOOL_NAME"
CACHE_DIR="${WINEX87_CACHE_DIR:-$HOME/Library/Caches/wine-rosetta-x87}"

say() { printf '%s\n' "$*"; }

say "This removes:"
say "  $INSTALL_DIR            (wine, x87 JIT, DXVK, shared prefix)"
say "  $STEAM_TOOL_DIR         (Steam compatibility tool)"
say "  $CACHE_DIR              (downloaded archives)"
say ""
say "Per-game prefixes under Steam's compatdata are left alone."
printf 'Continue? [y/N] '
read -r answer
case "$answer" in
    y|Y|yes|YES) ;;
    *) say "cancelled"; exit 1 ;;
esac

for path in "$INSTALL_DIR" "$STEAM_TOOL_DIR" "$CACHE_DIR"; do
    if [ -e "$path" ]; then
        rm -rf "$path"
        say "removed $path"
    else
        say "absent  $path"
    fi
done

say ""
say "Done. Quit and reopen Steam so it forgets the tool."
