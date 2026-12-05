# Wine + Rosetta x87 JIT for Apple Silicon

Run 32-bit DirectX 9 Windows games on Apple Silicon at full speed, including from Steam.

Wine's 32-bit x87 floating point is the single biggest reason old games crawl under
emulation on a Mac. This installs a Wine build that can hand x87 translation to a JIT, plus
DXVK on MoltenVK so D3D9 games render through Metal.

**Verified result on an M1 Mac:** Grand Theft Auto: San Andreas at a locked 60 FPS
(58.6 average, p50 16.66 ms, p99 18.7 ms), launched from Steam as a non-Steam shortcut.

| what | before | after |
|---|---|---|
| 32-bit x87 loop (same binary, same prefix) | 4.188 s | **0.169 s** (24x) |
| same loop, as a **child** process (the Steam case) | 4.188 s | **0.203 s** (20x) |
| x86_64 x87 `fdivp` (control) | 283 ms | **0.96 ms** (294x) |
| GTA:SA dense-traffic scene | 8.8 FPS (Wine 11.0) | **59.7 FPS** |

---

## The problem

Apple Silicon cannot execute x86 code natively. Rosetta 2 translates x86_64 well, but
32-bit x86 goes through Wine's WoW64 layer, and x87 floating point has no cheap ARM
equivalent. Games from the 2001-2006 era use x87 for *everything*: transforms, physics,
AI, culling. The CPU cost of emulating it dwarfs the GPU work, which is why a game can look
trivial and still run at 9 FPS.

The fix is to translate x87 to ARM once and cache it, instead of interpreting it per
instruction. `rosettax87_jit` does exactly that by patching Rosetta's translator. Wine just
has to let it in.

## Why this specific Wine build

`rosettax87_jit` ships a `runtime_loader` that attaches to a process and patches Rosetta.
Something has to launch every game process under it. Upstream Wine had a hook for that:

```
ROSETTA_X87_PATH=/path/to/runtime_loader
```

**Wine staging 11.6 is the last published build that still honours it.** It was dropped
from `wine@devel` afterwards: 11.23 contains no trace of `ROSETTA_X87_PATH`, so on current
Wine the variable is silently ignored and the game runs unpatched. That is why the widely-shared guide stopped working, and why this project pins
the build instead of following `brew`.

The hook lives in `ntdll.so`, which Wine loads into **every** process it starts. That is
the property that makes Steam work: a game launched by Steam as a child process is wrapped
too, not just a game you start by hand.

| build | `ROSETTA_X87_PATH` |
|---|---|
| Wine staging **11.6** (aitorciki) | **yes**, in `ntdll.so` |
| wine@devel 11.23 (Gcenx) | no, verified absent |
| CrossOver WineCX | no |

## Requirements

- Apple Silicon Mac (M1 or later). Intel Macs do not need this and cannot use it.
- macOS 14 or later (tested on macOS 27.2.1).
- Rosetta 2: `softwareupdate --install-rosetta --agree-to-license`
- ~2.5 GB of disk for the install, plus a few hundred MB of downloads.
- Steam is optional.

## Install

```bash
git clone https://github.com/rsetiawan7/wine-rosetta-x87.git
cd wine-rosetta-x87
./install.sh
```

The installer:

1. checks the platform and Rosetta
2. downloads and **checksum-verifies** three pinned upstream archives (~300 MB)
3. extracts Wine 11.6 staging, the x87 JIT, and DXVK
4. creates a shared prefix and prepares it
5. registers the Steam compatibility tool, if Steam is installed

Everything is idempotent. Re-running is safe and reuses the download cache.

Options:

| flag | meaning |
|---|---|
| `--install-dir DIR` | install somewhere other than `~/Applications/Wine-RosettaX87` |
| `--cache-dir DIR` | where archives are kept (default `~/Library/Caches/wine-rosetta-x87`) |
| `--no-steam` | skip Steam integration |
| `--steam` | force Steam integration even if Steam is not detected |

## Steam

The installer registers a compatibility tool named
**Wine 11.6 + Rosetta x87 (DXVK/Metal)**.

1. **Quit and reopen Steam.** Tools are scanned at startup.
2. **Settings -> Compatibility -> Default compatibility tool** and pick it. It also appears
   per game under **Properties -> Compatibility**.
3. Launch the game.

Each game gets its own prefix at
`~/Library/Application Support/Steam/steamapps/compatdata/<appid>/pfx`, created and
prepared automatically on first launch. The first launch of a game bootstraps its prefix
and takes about a minute.

> **Non-Steam shortcuts work the same way.** Add the `.exe` with *Add a Game -> Add a
> Non-Steam Game*, then set the compatibility tool on that shortcut. This is the
> configuration verified at 60 FPS.

If Steam shows no tool: the tool directory is
`~/Library/Application Support/Steam/compatibilitytools.d/wine-rosetta-x87-11.6`. Check
that `compatibilitytool.vdf` is present and that Steam was restarted after install.

## Without Steam

```bash
~/Applications/Wine-RosettaX87/winex87 "C:\Games\Some Game\game.exe"
```

Or from a Mac path, since Wine accepts either:

```bash
~/Applications/Wine-RosettaX87/winex87 "/Users/you/Games/Some Game/game.exe"
```

Environment knobs:

| variable | default | meaning |
|---|---|---|
| `WINEPREFIX` | `<install>/prefix` | use a different prefix |
| `WINEX87_DXVK` | `1` | `0` keeps Wine's own d3d9 |
| `MTL_HUD_ENABLED` | `0` | `1` shows the Metal performance HUD |
| `WINEX87_DESKTOP` | `1680x1050` | virtual desktop size |
| `WINEDEBUG` | `-all` | set to `err+all` when debugging |

## What gets installed

```
~/Applications/Wine-RosettaX87/
├── Wine Staging.app/     Wine 11.6 staging, with MoltenVK bundled
├── rx87/
│   ├── runtime_loader    the x87 JIT
│   └── libRuntimeRosettax87
├── dxvk/
│   ├── x32/d3d9.dll      DXVK 1.10.3 async, 32-bit
│   └── x64/d3d9.dll      DXVK 1.10.3 async, 64-bit
├── prefix/               shared prefix for the CLI launcher
└── winex87               command-line launcher
```

Plus the Steam tool under `compatibilitytools.d/`.

## First launch: the black 30 FPS window

Wine does not present frames until input reaches the game's client area. A freshly opened
window therefore sits at the idle 30 FPS showing black or the desktop. **Click once inside
the window** and it jumps to full speed. This is a Wine behaviour, not a fault.

## Frame rate caps

Many games of this era default to a 30 FPS frame limiter or VSync-on setting. That is the
game, not this stack: turn off the frame limiter in the game's display options before
judging performance. Verify with the Metal HUD (`MTL_HUD_ENABLED=1`), which shows the real
present rate.

## Limitations

- **DirectX 9 only.** This ships DXVK's d3d9 plus Wine's builtin d3d8/d3d11/d3d10. There is
  no DXVK 11/12 here, and no D3DMetal. For DX11/DX12 titles use CrossOver or Steam's
  built-in CrossOver tools, which do have D3DMetal.
- **Not a general Wine replacement.** This is a pinned 11.6 staging build chosen for one
  patch. Newer Wine has fixes this build lacks.
- **SIP and Rosetta updates.** The loader patches Rosetta's runtime in memory. A macOS
  update that changes Rosetta may need a matching `rosettax87_jit` release.
- **Measured on one machine** (M1, 8 GB, macOS 27.2.1). Absolute numbers elsewhere will
  differ; the ratios are the meaningful part.
- **Steam-DRM (CEG) titles will not start.** Games whose `.exe` is CEG-wrapped need a
  Windows Steam client to decrypt them, which this tool does not stage. They fail with
  `Application load error 5:0000065434`. Verified with GTA: Vice City (appid 12110).
  DRM-free builds of the same games work. See
  [TROUBLESHOOTING](docs/TROUBLESHOOTING.md#steam-drm-ceg-games-do-not-start).

## More

- [`docs/HOW-IT-WORKS.md`](docs/HOW-IT-WORKS.md) - the three translation layers, why the
  hook point is `ntdll.so`, and how the Steam tool contract works.
- [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) - symptom-to-cause table, including
  `0xc06d007e` and the video-mode error.
- [`docs/MEASUREMENTS.md`](docs/MEASUREMENTS.md) - how the numbers were taken.

## Uninstall

```bash
./uninstall.sh
```

Per-game prefixes under Steam's `compatdata` are left in place deliberately.

## Credits

This stands entirely on other people's work:

- [rosettax87_jit](https://github.com/Lifeisawful/rosettax87_jit) by Lifeisawful - the x87 JIT.
- [macOS_Wine_builds](https://github.com/aitorciki/macOS_Wine_builds) 11.6 by aitorciki -
  the last Wine build carrying the `ROSETTA_X87_PATH` patch.
- [d9vk](https://github.com/Sikarugir-App/d9vk) by Sikarugir-App - DXVK built for macOS.
- [MoltenVK](https://github.com/KhronosGroup/MoltenVK) - Vulkan on Metal, bundled in the
  Wine build.
- The original setup guide from r/macgaming that put these pieces together.

The scripts and documentation here are MIT licensed. The downloaded components keep their
own licenses.
