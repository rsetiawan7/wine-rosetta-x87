# How it works

Three translation layers sit between a Windows game and an M1 GPU. Knowing which one is
slow is the whole trick.

```mermaid
flowchart LR
    A["gta_sa.exe<br/>32-bit x86 PE"] -->|"Wine WoW64"| B["x86_64 wine process"]
    B -->|"Rosetta 2"| C["ARM64"]
    A -->|"D3D9 calls"| D["DXVK d3d9.dll"]
    D -->|"Vulkan"| E["MoltenVK"]
    E -->|"Metal"| F["Apple GPU"]
    A -->|"x87 instructions"| G["x87 JIT<br/>(runtime_loader)"]
```

The slow layer is the one nobody thinks about: **x87 floating point**.

## Layer 1: x87 (the bottleneck)

Old 32-bit games do nearly all math on the x87 FPU: a stack of 80-bit registers with
instructions like `fld`, `fmul`, `faddp`, `fdiv`, `fsin`. ARM has no equivalent, so
something must emulate it.

Without help, Rosetta translates each x87 instruction into a call into a runtime routine,
per instruction, every frame. That is the 8.8 FPS number.

`rosettax87_jit` instead patches Rosetta's `translate_insn` entry so x87 sequences are
translated into ARM once and cached. Measured on the same binary and prefix:

| | 32-bit x87 loop |
|---|---|
| Wine, no JIT | 4.188 s |
| Wine + `ROSETTA_X87_PATH` | **0.169 s** |

## Layer 2: why `ntdll.so` is the hook point

`runtime_loader` is a launcher: it `exec`s a program, attaches with `task_for_pid`, waits
for the exec, then patches Rosetta in the target.

You could wrap `wine` itself, but that only covers the first process. Wine splits work
across processes: the game, `services.exe`, `explorer.exe`, and anything a game launcher
starts. A game launched by **Steam** is a child of a Steam process, so wrapping `wine`
from outside does not reach it.

Wine 11.6's `ntdll.so` does the wrapping from *inside*: every Wine process loads `ntdll.so`,
and when it sees `ROSETTA_X87_PATH` it re-executes itself under `runtime_loader`. So the
hook is per-process and covers children automatically.

Measured through Steam's own launch path, on a child of `wine cmd`:

| | 32-bit x87 loop |
|---|---|
| plain wine | 4.188 s |
| via the compatibility tool (child process) | **0.203 s** |

That is why this project pins Wine 11.6 rather than tracking current Wine. `wine@devel`
dropped the patch afterwards; on 11.23 the string `ROSETTA_X87` does not appear anywhere in
the tree, so the variable is silently ignored.

## Layer 3: D3D9 to Metal

`d3d9.dll` from DXVK translates Direct3D 9 into Vulkan. MoltenVK presents Vulkan on Metal.
MoltenVK ships inside this Wine build as `lib/libMoltenVK.dylib`, so there is no Vulkan ICD
to install: that is why DXVK works here and not under CrossOver, which has no ICD on this
host and silently falls back to Wine's own (much slower) d3d9.

For the game to load DXVK at all, two things must be true:

1. `d3d9.dll` (DXVK) exists in the prefix's `system32` / `syswow64`.
2. Wine is told to prefer native over builtin: `WINEDLLOVERRIDES=d3d9=n`.

Get either wrong and you get a specific failure, not a slow game:

- override set, no native DLL -> `Unhandled exception 0xc06d007e` (ERROR_MOD_NOT_FOUND)
- no override -> Wine's builtin d3d9, no Metal, low FPS

## The virtual desktop

Games from this era call `ChangeDisplaySettings` and check the result. In a Wine virtual
desktop they succeed; without one they abort with:

```
Cannot find 1680x1050x32 video mode
```

There are two ways to give Wine a desktop, and only one of them is compatible with the JIT:

| approach | result |
|---|---|
| `wine explorer /desktop=X,1680x1050 game.exe` | game runs in a **child process** that `ROSETTA_X87_PATH` does not wrap |
| registry `HKCU\Software\Wine\Explorer\Desktop` | desktop is provided by the same process, JIT applies |

So the tool writes the registry keys instead of using `explorer`.

## The Steam compatibility tool contract

Steam looks in `~/Library/Application Support/Steam/compatibilitytools.d/` for directories
containing:

```
toolmanifest.vdf        {"manifest": {"version": "2", "commandline": "/run %verb%"}}
compatibilitytool.vdf   the compat_tools block: install_path, display_name, os lists
flavor                  "rosetta"  (tells Steam this is an x86-on-ARM64 runner)
build                   a version string, shown in logs
run                     executable; Steam calls it with a verb
```

Steam invokes `run` with two verbs that matter:

```
run getcompatpath <appid>            -> print the per-app prefix directory
run waitforexitandrun <exe> [args]   -> run the game and block until it exits
```

Environment Steam provides:

| variable | use |
|---|---|
| `STEAM_COMPAT_DATA_PATH` | per-app dir; the prefix is `<it>/pfx` |
| `STEAM_COMPAT_INSTALL_PATH` | the game's directory; `cd` here before launching |
| `STEAM_COMPAT_APP_ID` | the app id |

The tool then:

1. sets `WINEPREFIX=$STEAM_COMPAT_DATA_PATH/pfx`
2. stages DXVK into that prefix (idempotent; keeps the builtin as `d3d9.dll.winebackup`)
3. writes the registry virtual desktop once, marked by a file so it is not re-applied
4. exports `ROSETTA_X87_PATH` and execs Wine

A `setup` verb exists for the same preparation without launching anything, which is what
`install.sh` uses for the shared prefix and what you use to repair a broken prefix:

```bash
WINEPREFIX="/path/to/pfx" \
  "$HOME/Library/Application Support/Steam/compatibilitytools.d/wine-rosetta-x87-11.6/run" setup
```

## Why the prefix matters

Steam gives every app its own prefix. A tool that assumes one shared prefix will work for
your first game and fail for the next one, with DXVK missing. That is why staging happens
inside `run`, against whatever prefix Steam hands over, rather than once at install time.

## What the JIT does not fix

- GPU-bound work: that is DXVK and MoltenVK's job.
- 64-bit games: they never touch the 32-bit x87 path, though the JIT still accelerates
  x86_64 x87 (measured 209-434x on synthetic loops).
- The game's own frame limiter: a 30 FPS cap in the options menu is not a translation
  problem.
