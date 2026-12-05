# Troubleshooting

## Quick table

| symptom | cause | fix |
|---|---|---|
| `Unhandled exception 0xc06d007e` | DXVK asked for but no native `d3d9.dll` in the prefix | see [0xc06d007e](#unhandled-exception-0xc06d007e) |
| `Cannot find 1680x1050x32 video mode` | no Wine virtual desktop | see [video mode](#cannot-find-1680x1050x32-video-mode) |
| Window is black and stuck at 30 FPS | Wine needs input before it presents | click once inside the window |
| Runs at exactly 30 FPS, otherwise fine | the game's own frame limiter | turn it off in the game's display options |
| 8-15 FPS, low GPU use | the x87 JIT is not active | see [JIT not active](#jit-not-active) |
| `Failed to load dll ... c000007b` | wrong Wine build (WoW64 regression) | reinstall; use this tool's Wine 11.6 |
| Tool missing from Steam's dropdown | Steam not restarted, or bad `.vdf` | see [Steam tool not listed](#steam-tool-not-listed) |
| Game launches then dies instantly | Steam session ended, prefix killed | launch from the Steam window |
| `wine: '/tmp' is not owned by you` | prefix on a shared path | put `WINEPREFIX` under your home |
| `Missing Vulkan device` / DXVK falls back | `libMoltenVK.dylib` missing | reinstall the Wine build |

## Verify the JIT is actually active

The loader shows up as a process wrapping the game:

```bash
pgrep -fl runtime_loader
```

A healthy launch looks like:

```
/Users/you/Applications/Wine-RosettaX87/rx87/runtime_loader \
  .../wine/bin/wine C:\Games\...\game.exe
```

If that process is absent, `ROSETTA_X87_PATH` is not reaching Wine, or this is not Wine
11.6. Confirm the build:

```bash
"$HOME/Applications/Wine-RosettaX87/Wine Staging.app/Contents/Resources/wine/bin/wine" --version
# wine-11.6 (Staging)

grep -l ROSETTA_X87 "$HOME/Applications/Wine-RosettaX87/Wine Staging.app/Contents/Resources/wine/lib/wine/x86_64-unix/ntdll.so"
```

If the second command prints nothing, the installed Wine is not the patched build.

### JIT not active

| check | expected |
|---|---|
| `wine --version` | `wine-11.6 (Staging)` |
| `ROSETTA_X87_PATH` set in the launch environment | path to `rx87/runtime_loader` |
| `rx87/runtime_loader` exists and is executable | yes |
| `pgrep -fl runtime_loader` during play | one process |

Under Steam the tool sets the variable itself. If you set `ROSETTA_X87_PATH` in the game's
launch options instead, Steam may strip it: prefer the compatibility tool.

## `Unhandled exception 0xc06d007e`

`0xc06d007e` is `ERROR_MOD_NOT_FOUND`: a delay-loaded DLL could not be found. With this
stack it means Wine was told to prefer the **native** `d3d9.dll` (DXVK) but no native copy
exists in the prefix.

The compatibility tool stages DXVK per prefix and only sets the override once a native copy
is in place, so this should not happen. If it does, the staging failed, usually because the
prefix is read-only or the install moved.

```bash
PFX="$HOME/Library/Application Support/Steam/steamapps/compatdata/<appid>/pfx"

# What is in there now?
ls -l "$PFX/drive_c/windows/syswow64/d3d9.dll" \
      "$PFX/drive_c/windows/system32/d3d9.dll"
# DXVK 32-bit is ~4.0 MB, DXVK 64-bit ~3.8 MB. Wine's builtin is ~1.3 MB.

# Repair: the setup verb restages DXVK and rewrites the virtual desktop.
WINEPREFIX="$PFX" \
  "$HOME/Library/Application Support/Steam/compatibilitytools.d/wine-rosetta-x87-11.6/run" setup
```

If the install directory moved, the baked path inside `run` is stale: re-run `install.sh`,
or override it with `WINEX87_HOME=/new/path`.

## `Cannot find 1680x1050x32 video mode`

The game asked Windows for a display mode and got nothing. Wine needs a virtual desktop.

The tool sets this automatically, in the prefix registry:

```
HKCU\Software\Wine\Explorer          Desktop = "Default"
HKCU\Software\Wine\Explorer\Desktops Default = "1680x1050"
```

To change the size, set it in the game's Steam launch options:

```
WINEX87_DESKTOP=1920x1200 %command%
```

Or by hand:

```bash
WINE="$HOME/Applications/Wine-RosettaX87/Wine Staging.app/Contents/Resources/wine/bin/wine"
WINEPREFIX="$PFX" "$WINE" reg add 'HKCU\Software\Wine\Explorer' /v Desktop /t REG_SZ /d Default /f
WINEPREFIX="$PFX" "$WINE" reg add 'HKCU\Software\Wine\Explorer\Desktops' /v Default /t REG_SZ /d 1920x1200 /f
```

**Do not** use `wine explorer /desktop=...` as a workaround. It moves the game into a child
process that `ROSETTA_X87_PATH` does not wrap, so you get the video mode fixed and the x87
JIT gone.

## Black window at 30 FPS

Wine does not present frames until input reaches the game's client area. Click once inside
the window. The title bar (or the Metal HUD, if `MTL_HUD_ENABLED=1`) then shows the real
rate.

If a click does not help, something else holds keyboard focus: an app on another display
still swallows the keystroke. Minimise other apps and click again.

## Steam tool not listed

```bash
TOOL="$HOME/Library/Application Support/Steam/compatibilitytools.d/wine-rosetta-x87-11.6"
ls "$TOOL"
# run  toolmanifest.vdf  compatibilitytool.vdf  flavor  build
```

- All five files must exist, and `run` must be executable (`chmod 755`).
- The key inside `compatibilitytool.vdf` must match the directory name.
- Restart Steam. Tools are scanned at startup only.
- `Settings -> Compatibility -> Show all compatibility tools` should be on.

## Steam launch dies immediately

If Steam's session ended (client closed, another launch killed the prefix), the game is
sent `SIGTERM` and exits with status 143. Launch from the Steam window rather than a
terminal or a stale shortcut.

## Wrong FPS, but everything looks right

Check these in order:

1. **Metal HUD** (`MTL_HUD_ENABLED=1` in launch options). No HUD means the game is not on
   the Metal path: DXVK is not loading.
2. **Frame limiter** in the game's own options. A flat 30 or 60 is the game, not the stack.
3. **`pgrep -fl runtime_loader`** during play. No process means no x87 JIT.
4. **`WINEDEBUG=err+all`** in launch options, then read the log. Look for `DXVK` version
   lines: `info: DXVK: v1.10.3-...` means DXVK loaded.

## Steam-DRM (CEG) games do not start

Symptom, in a dialog titled **Steam Error**:

```
Application load error 5:0000065434
```

This is **not** a Wine or x87 problem. The game's `.exe` is wrapped in Steam's CEG DRM:
encrypted, and decrypted at runtime only by a running Windows Steam client. A tell-tale is
that `objdump -h gta-vc.exe` cannot even parse the file, and the executable is much smaller
than a retail build.

Confirmed on: **Grand Theft Auto: Vice City** (appid 12110), Steam build, `gta-vc.exe`
3.6 MB. It fails the same way whether launched directly, with Steam's bridge DLLs staged by
hand, or through `steam://rungameid/12110`.

CrossOver's tools work around this by staging a Windows Steam client bridge
(`steamclient.dll`, `lsteamclient.dll`, `tier0_s64.dll`, `vstdlib_s64.dll`) into the prefix
and routing through the native client. This tool does not do that: it deliberately keeps the
launch path to wine plus the x87 JIT.

Options, in order of practicality:

1. **Use a DRM-free build of the game.** Retail/disc or GOG copies of these titles are not
   CEG-wrapped, so they start under this tool directly. This is the usual answer for the
   GTA III-era games.
2. **Use CrossOver or Steam's own CrossOver-based tools for that title.** They have the
   bridge. You lose the x87 JIT, so expect the slow path this project exists to avoid.
3. **Patch the DRM out.** Out of scope here, and legally delicate.

Games that are *not* CEG-wrapped are unaffected. GTA: San Andreas from a retail install was
verified working at 57-60 FPS; it has no Steam DRM.

To check a title before installing this: if the `.exe` is a normal PE that `objdump -h` can
list sections for, it is not CEG-wrapped.

## Reverting DXVK for one game

The tool keeps Wine's original DLL:

```bash
cp -p "$PFX/drive_c/windows/syswow64/d3d9.dll.winebackup" \
      "$PFX/drive_c/windows/syswow64/d3d9.dll"
```

Or launch with `WINEX87_DXVK=0` when using the CLI launcher. Under Steam, add
`WINEDLLOVERRIDES=d3d9=b` to the game's launch options.

## Collecting a useful log

Steam, game launch options:

```
WINEDEBUG=err+all,warn+d3d %command%
```

Without Steam:

```bash
WINEDEBUG=err+all ~/Applications/Wine-RosettaX87/winex87 game.exe 2> wine.log
```

Attach that log, the output of `wine --version`, `uname -m`, and `sw_vers` when reporting a
problem.

## macOS updates

The loader patches Rosetta's runtime in memory. A macOS update can change Rosetta's layout,
in which case the loader fails to find its offsets. Re-check for a newer
[rosettax87_jit](https://github.com/Lifeisawful/rosettax87_jit) release before assuming
something else broke.
